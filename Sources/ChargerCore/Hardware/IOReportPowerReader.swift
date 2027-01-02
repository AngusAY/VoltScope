import Darwin
import Foundation

/// Hardware-measured Apple Silicon subsystem power breakdown sampled via read-only `IOReport`
/// (`Energy Model` channels, zero `sudo`). Returns `nil` on Intel Macs or if unavailable.
public struct SubsystemPowerBreakdown: Sendable, Codable, Hashable {
    public let cpuWatts: Double
    public let gpuWatts: Double
    public let aneWatts: Double
    public let dramWatts: Double
    public let otherSocWatts: Double
    public let sampleDurationSec: Double

    public var totalSocWatts: Double {
        cpuWatts + gpuWatts + aneWatts + dramWatts + otherSocWatts
    }

    public init(
        cpuWatts: Double,
        gpuWatts: Double,
        aneWatts: Double,
        dramWatts: Double,
        otherSocWatts: Double = 0,
        sampleDurationSec: Double
    ) {
        self.cpuWatts = max(0, cpuWatts)
        self.gpuWatts = max(0, gpuWatts)
        self.aneWatts = max(0, aneWatts)
        self.dramWatts = max(0, dramWatts)
        self.otherSocWatts = max(0, otherSocWatts)
        self.sampleDurationSec = max(0, sampleDurationSec)
    }
}

/// Read-only dynamic loader for macOS `libIOReport.dylib` Energy Model counters.
/// Thread-safe and degrades cleanly to `nil` when not supported.
public final class IOReportPowerReader: @unchecked Sendable {
    private typealias CopyChannelsInGroupFn = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias CreateSubscriptionFn = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary?, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?, UInt64, CFTypeRef?) -> UnsafeMutableRawPointer?
    private typealias CreateSamplesFn = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary?, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias CreateSamplesDeltaFn = @convention(c) (CFDictionary?, CFDictionary?, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias ChannelGetStringFn = @convention(c) (CFDictionary?) -> Unmanaged<CFString>?
    private typealias SimpleGetIntFn = @convention(c) (CFDictionary?, Int32) -> Int64

    private let lock = NSLock()
    private var handle: UnsafeMutableRawPointer?
    private var subscription: UnsafeMutableRawPointer?
    private var subscribedChannels: CFMutableDictionary?
    private var lastSample: CFDictionary?
    private var lastSampleTime: Date?
    private var initialized = false

    private var fnCopyChannelsInGroup: CopyChannelsInGroupFn?
    private var fnCreateSubscription: CreateSubscriptionFn?
    private var fnCreateSamples: CreateSamplesFn?
    private var fnCreateSamplesDelta: CreateSamplesDeltaFn?
    private var fnGetChannelName: ChannelGetStringFn?
    private var fnGetUnitLabel: ChannelGetStringFn?
    private var fnSimpleGetInt: SimpleGetIntFn?

    public init() {}

    deinit {
        lastSample = nil
        subscribedChannels = nil
        subscription = nil
        if let h = handle {
            dlclose(h)
        }
    }

    /// Samples Apple Silicon Energy Model delta watts since the previous call.
    /// The very first call warms up the baseline sample and returns `nil`.
    public func sampleDelta() -> SubsystemPowerBreakdown? {
        lock.lock()
        defer { lock.unlock() }

        if !initialized {
            initialized = true
            setupLocked()
        }

        guard let sub = subscription,
              let channels = subscribedChannels,
              let createSamples = fnCreateSamples,
              let createDelta = fnCreateSamplesDelta,
              let getName = fnGetChannelName,
              let getUnit = fnGetUnitLabel,
              let getInt = fnSimpleGetInt else {
            return nil
        }

        let now = Date()
        guard let currentSample = createSamples(sub, channels, nil)?.takeRetainedValue() else {
            return nil
        }

        defer {
            lastSample = currentSample
            lastSampleTime = now
        }

        guard let prevSample = lastSample, let prevTime = lastSampleTime else {
            return nil
        }

        let dt = now.timeIntervalSince(prevTime)
        guard dt >= 0.1 && dt <= 120.0 else {
            return nil
        }

        guard let deltaDict = createDelta(prevSample, currentSample, nil)?.takeRetainedValue() as? [String: Any],
              let channelArray = deltaDict["IOReportChannels"] as? [CFDictionary] else {
            return nil
        }

        var aggregateCpuW: Double?
        var clusterCpuW = 0.0
        var aggregateGpuW: Double?
        var clusterGpuW = 0.0
        var aneW = 0.0
        var dramW = 0.0
        var otherW = 0.0

        for ch in channelArray {
            guard let nameRef = getName(ch)?.takeUnretainedValue() else { continue }
            let name = nameRef as String
            let unit = (getUnit(ch)?.takeUnretainedValue() as String?) ?? ""
            let rawVal = getInt(ch, 0)
            guard rawVal > 0 else { continue }

            guard let joules = Self.convertToJoules(value: Double(rawVal), unit: unit) else { continue }
            let watts = joules / dt
            if watts <= 0 || watts > 400 { continue }

            let upper = name.uppercased()
            if upper == "CPU ENERGY" {
                aggregateCpuW = (aggregateCpuW ?? 0) + watts
            } else if upper == "GPU ENERGY" {
                aggregateGpuW = (aggregateGpuW ?? 0) + watts
            } else if upper.contains("ANE") {
                aneW += watts
            } else if upper.contains("DRAM") || upper.hasPrefix("DCS") {
                dramW += watts
            } else if upper.hasPrefix("ECPU") || upper.hasPrefix("PCPU") || upper.hasPrefix("EACC") || upper.hasPrefix("PACC") || (upper.contains("CPU") && !upper.contains("GPU")) {
                clusterCpuW += watts
            } else if upper.hasPrefix("GPU") {
                clusterGpuW += watts
            } else if upper.contains("SRAM") || upper.contains("PMGR") || upper.contains("AVE") || upper.contains("ISP") || upper.contains("DISP") {
                otherW += watts
            }
        }

        let cpuW = aggregateCpuW ?? clusterCpuW
        let gpuW = aggregateGpuW ?? clusterGpuW
        let total = cpuW + gpuW + aneW + dramW + otherW
        guard total > 0.01 else { return nil }

        return SubsystemPowerBreakdown(
            cpuWatts: cpuW,
            gpuWatts: gpuW,
            aneWatts: aneW,
            dramWatts: dramW,
            otherSocWatts: otherW,
            sampleDurationSec: dt
        )
    }

    private func setupLocked() {
        #if arch(arm64)
        guard let h = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY) else { return }
        handle = h

        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(h, name) else { return nil }
            return unsafeBitCast(ptr, to: type)
        }

        fnCopyChannelsInGroup = sym("IOReportCopyChannelsInGroup", as: CopyChannelsInGroupFn.self)
        fnCreateSubscription = sym("IOReportCreateSubscription", as: CreateSubscriptionFn.self)
        fnCreateSamples = sym("IOReportCreateSamples", as: CreateSamplesFn.self)
        fnCreateSamplesDelta = sym("IOReportCreateSamplesDelta", as: CreateSamplesDeltaFn.self)
        fnGetChannelName = sym("IOReportChannelGetChannelName", as: ChannelGetStringFn.self)
        fnGetUnitLabel = sym("IOReportChannelGetUnitLabel", as: ChannelGetStringFn.self)
        fnSimpleGetInt = sym("IOReportSimpleGetIntegerValue", as: SimpleGetIntFn.self)

        guard let copyGroup = fnCopyChannelsInGroup,
              let createSub = fnCreateSubscription,
              let rawChannels = copyGroup("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue() else {
            return
        }

        guard let mutable = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, rawChannels) else {
            return
        }

        var outSubChannels: Unmanaged<CFMutableDictionary>?
        guard let sub = createSub(nil, mutable, &outSubChannels, 0, nil) else {
            return
        }

        subscription = sub
        subscribedChannels = outSubChannels?.takeRetainedValue() ?? mutable
        #endif
    }

    /// Pure unit converter (exposed internal for unit testing).
    static func convertToJoules(value: Double, unit: String) -> Double? {
        let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "nJ": return value * 1e-9
        case "uJ", "µJ", "μJ": return value * 1e-6
        case "mJ": return value * 1e-3
        case "J": return value
        default: return nil
        }
    }
}
