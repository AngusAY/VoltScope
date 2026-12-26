import Foundation

public struct MacPowerProfile: Sendable, Codable, Hashable {
    public let modelIdentifier: String
    public let displayName: String
    public let fastChargeTargetWatts: Int
    public let peakLoadWatts: Int
    public let supportsEPR140W: Bool
    public let isCustomOverride: Bool
    public let isDesktopMac: Bool

    public init(
        modelIdentifier: String,
        displayName: String,
        fastChargeTargetWatts: Int,
        peakLoadWatts: Int,
        supportsEPR140W: Bool,
        isCustomOverride: Bool = false,
        isDesktopMac: Bool = false
    ) {
        self.modelIdentifier = modelIdentifier
        self.displayName = displayName
        self.fastChargeTargetWatts = fastChargeTargetWatts
        self.peakLoadWatts = peakLoadWatts
        self.supportsEPR140W = supportsEPR140W
        self.isCustomOverride = isCustomOverride
        self.isDesktopMac = isDesktopMac
    }

    public static func currentMacModelIdentifier() -> String {
        var size: Int = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Mac-Unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    public static func lookup(modelIdentifier: String, customTargetWatts: Int? = nil) -> MacPowerProfile {
        let base = knownProfiles[modelIdentifier] ?? inferFallback(modelIdentifier)
        if let custom = customTargetWatts, custom >= 20, custom <= 240 {
            return MacPowerProfile(
                modelIdentifier: base.modelIdentifier,
                displayName: base.displayName,
                fastChargeTargetWatts: custom,
                peakLoadWatts: max(base.peakLoadWatts, Int(Double(custom) * 0.85)),
                supportsEPR140W: custom >= 140 || base.supportsEPR140W,
                isCustomOverride: true,
                isDesktopMac: base.isDesktopMac
            )
        }
        return base
    }

    private static func inferFallback(_ id: String) -> MacPowerProfile {
        if id.hasPrefix("MacBookAir") {
            return MacPowerProfile(modelIdentifier: id, displayName: "MacBook Air (\(id))", fastChargeTargetWatts: 67, peakLoadWatts: 35, supportsEPR140W: false)
        }
        if id.hasPrefix("MacBookPro") {
            return MacPowerProfile(modelIdentifier: id, displayName: "MacBook Pro (\(id))", fastChargeTargetWatts: 96, peakLoadWatts: 85, supportsEPR140W: false)
        }
        if id.hasPrefix("iMac") || id.hasPrefix("Macmini") || id.hasPrefix("MacPro") {
            return MacPowerProfile(modelIdentifier: id, displayName: "Desktop Mac (\(id))", fastChargeTargetWatts: 96, peakLoadWatts: 100, supportsEPR140W: false, isDesktopMac: true)
        }
        return MacPowerProfile(modelIdentifier: id, displayName: "Mac (\(id))", fastChargeTargetWatts: 96, peakLoadWatts: 75, supportsEPR140W: false)
    }

    private static let knownProfiles: [String: MacPowerProfile] = [
        // MacBook Pro 13-inch (Apple Silicon)
        "MacBookPro17,1": MacPowerProfile(modelIdentifier: "MacBookPro17,1", displayName: "MacBook Pro 13\" (M1)", fastChargeTargetWatts: 61, peakLoadWatts: 40, supportsEPR140W: false),
        "Mac14,7": MacPowerProfile(modelIdentifier: "Mac14,7", displayName: "MacBook Pro 13\" (M2)", fastChargeTargetWatts: 67, peakLoadWatts: 42, supportsEPR140W: false),

        // MacBook Pro 14-inch (Apple Silicon)
        "MacBookPro18,3": MacPowerProfile(modelIdentifier: "MacBookPro18,3", displayName: "MacBook Pro 14\" (M1 Pro)", fastChargeTargetWatts: 96, peakLoadWatts: 75, supportsEPR140W: false),
        "MacBookPro18,4": MacPowerProfile(modelIdentifier: "MacBookPro18,4", displayName: "MacBook Pro 14\" (M1 Max)", fastChargeTargetWatts: 96, peakLoadWatts: 90, supportsEPR140W: false),
        "Mac14,5": MacPowerProfile(modelIdentifier: "Mac14,5", displayName: "MacBook Pro 14\" (M2 Max)", fastChargeTargetWatts: 96, peakLoadWatts: 90, supportsEPR140W: false),
        "Mac14,9": MacPowerProfile(modelIdentifier: "Mac14,9", displayName: "MacBook Pro 14\" (M2 Pro)", fastChargeTargetWatts: 96, peakLoadWatts: 80, supportsEPR140W: false),
        "Mac15,3": MacPowerProfile(modelIdentifier: "Mac15,3", displayName: "MacBook Pro 14\" (M3)", fastChargeTargetWatts: 96, peakLoadWatts: 55, supportsEPR140W: false),
        "Mac15,6": MacPowerProfile(modelIdentifier: "Mac15,6", displayName: "MacBook Pro 14\" (M3 Pro)", fastChargeTargetWatts: 96, peakLoadWatts: 80, supportsEPR140W: false),
        "Mac15,8": MacPowerProfile(modelIdentifier: "Mac15,8", displayName: "MacBook Pro 14\" (M3 Max)", fastChargeTargetWatts: 96, peakLoadWatts: 95, supportsEPR140W: false),
        "Mac16,1": MacPowerProfile(modelIdentifier: "Mac16,1", displayName: "MacBook Pro 14\" (M4)", fastChargeTargetWatts: 96, peakLoadWatts: 55, supportsEPR140W: false),
        "Mac16,6": MacPowerProfile(modelIdentifier: "Mac16,6", displayName: "MacBook Pro 14\" (M4 Pro)", fastChargeTargetWatts: 96, peakLoadWatts: 85, supportsEPR140W: false),
        "Mac16,8": MacPowerProfile(modelIdentifier: "Mac16,8", displayName: "MacBook Pro 14\" (M4 Max)", fastChargeTargetWatts: 96, peakLoadWatts: 95, supportsEPR140W: false),
        "Mac17,2": MacPowerProfile(modelIdentifier: "Mac17,2", displayName: "MacBook Pro 14\" (M5)", fastChargeTargetWatts: 96, peakLoadWatts: 60, supportsEPR140W: false),

        // MacBook Pro 16-inch (Apple Silicon — EPR 140W)
        "MacBookPro18,1": MacPowerProfile(modelIdentifier: "MacBookPro18,1", displayName: "MacBook Pro 16\" (M1 Pro)", fastChargeTargetWatts: 140, peakLoadWatts: 95, supportsEPR140W: true),
        "MacBookPro18,2": MacPowerProfile(modelIdentifier: "MacBookPro18,2", displayName: "MacBook Pro 16\" (M1 Max)", fastChargeTargetWatts: 140, peakLoadWatts: 115, supportsEPR140W: true),
        "Mac14,6": MacPowerProfile(modelIdentifier: "Mac14,6", displayName: "MacBook Pro 16\" (M2 Max)", fastChargeTargetWatts: 140, peakLoadWatts: 120, supportsEPR140W: true),
        "Mac14,10": MacPowerProfile(modelIdentifier: "Mac14,10", displayName: "MacBook Pro 16\" (M2 Pro)", fastChargeTargetWatts: 140, peakLoadWatts: 100, supportsEPR140W: true),
        "Mac15,7": MacPowerProfile(modelIdentifier: "Mac15,7", displayName: "MacBook Pro 16\" (M3 Pro)", fastChargeTargetWatts: 140, peakLoadWatts: 100, supportsEPR140W: true),
        "Mac15,9": MacPowerProfile(modelIdentifier: "Mac15,9", displayName: "MacBook Pro 16\" (M3 Max)", fastChargeTargetWatts: 140, peakLoadWatts: 125, supportsEPR140W: true),
        "Mac16,5": MacPowerProfile(modelIdentifier: "Mac16,5", displayName: "MacBook Pro 16\" (M4 Max)", fastChargeTargetWatts: 140, peakLoadWatts: 130, supportsEPR140W: true),
        "Mac16,7": MacPowerProfile(modelIdentifier: "Mac16,7", displayName: "MacBook Pro 16\" (M4 Pro)", fastChargeTargetWatts: 140, peakLoadWatts: 105, supportsEPR140W: true),

        // MacBook Air (Apple Silicon)
        "MacBookAir10,1": MacPowerProfile(modelIdentifier: "MacBookAir10,1", displayName: "MacBook Air 13\" (M1)", fastChargeTargetWatts: 60, peakLoadWatts: 30, supportsEPR140W: false),
        "Mac14,2": MacPowerProfile(modelIdentifier: "Mac14,2", displayName: "MacBook Air 13\" (M2)", fastChargeTargetWatts: 67, peakLoadWatts: 35, supportsEPR140W: false),
        "Mac14,15": MacPowerProfile(modelIdentifier: "Mac14,15", displayName: "MacBook Air 15\" (M2)", fastChargeTargetWatts: 70, peakLoadWatts: 38, supportsEPR140W: false),
        "Mac15,12": MacPowerProfile(modelIdentifier: "Mac15,12", displayName: "MacBook Air 13\" (M3)", fastChargeTargetWatts: 70, peakLoadWatts: 35, supportsEPR140W: false),
        "Mac15,13": MacPowerProfile(modelIdentifier: "Mac15,13", displayName: "MacBook Air 15\" (M3)", fastChargeTargetWatts: 70, peakLoadWatts: 38, supportsEPR140W: false),
        "Mac16,12": MacPowerProfile(modelIdentifier: "Mac16,12", displayName: "MacBook Air 13\" (M4)", fastChargeTargetWatts: 70, peakLoadWatts: 38, supportsEPR140W: false),
        "Mac16,13": MacPowerProfile(modelIdentifier: "Mac16,13", displayName: "MacBook Air 15\" (M4)", fastChargeTargetWatts: 70, peakLoadWatts: 40, supportsEPR140W: false),

        // Intel MacBooks (USB-C PD)
        "MacBookPro16,1": MacPowerProfile(modelIdentifier: "MacBookPro16,1", displayName: "MacBook Pro 16\" (Intel)", fastChargeTargetWatts: 96, peakLoadWatts: 90, supportsEPR140W: false),
        "MacBookPro16,4": MacPowerProfile(modelIdentifier: "MacBookPro16,4", displayName: "MacBook Pro 16\" (Intel 5600M)", fastChargeTargetWatts: 96, peakLoadWatts: 95, supportsEPR140W: false),
        "MacBookPro16,2": MacPowerProfile(modelIdentifier: "MacBookPro16,2", displayName: "MacBook Pro 13\" (Intel 4-Port)", fastChargeTargetWatts: 61, peakLoadWatts: 50, supportsEPR140W: false),
        "MacBookPro16,3": MacPowerProfile(modelIdentifier: "MacBookPro16,3", displayName: "MacBook Pro 13\" (Intel 2-Port)", fastChargeTargetWatts: 61, peakLoadWatts: 45, supportsEPR140W: false),
        "MacBookPro15,1": MacPowerProfile(modelIdentifier: "MacBookPro15,1", displayName: "MacBook Pro 15\" (Intel)", fastChargeTargetWatts: 87, peakLoadWatts: 85, supportsEPR140W: false),
        "MacBookPro15,2": MacPowerProfile(modelIdentifier: "MacBookPro15,2", displayName: "MacBook Pro 13\" (Intel)", fastChargeTargetWatts: 61, peakLoadWatts: 48, supportsEPR140W: false),
        "MacBookAir9,1": MacPowerProfile(modelIdentifier: "MacBookAir9,1", displayName: "MacBook Air 13\" (Intel)", fastChargeTargetWatts: 45, peakLoadWatts: 30, supportsEPR140W: false),

        // Desktop Macs (No internal battery)
        "Mac13,1": MacPowerProfile(modelIdentifier: "Mac13,1", displayName: "Mac Studio (M1 Max)", fastChargeTargetWatts: 100, peakLoadWatts: 140, supportsEPR140W: false, isDesktopMac: true),
        "Mac13,2": MacPowerProfile(modelIdentifier: "Mac13,2", displayName: "Mac Studio (M1 Ultra)", fastChargeTargetWatts: 100, peakLoadWatts: 215, supportsEPR140W: false, isDesktopMac: true),
        "Mac14,3": MacPowerProfile(modelIdentifier: "Mac14,3", displayName: "Mac mini (M2)", fastChargeTargetWatts: 65, peakLoadWatts: 50, supportsEPR140W: false, isDesktopMac: true),
        "Mac14,12": MacPowerProfile(modelIdentifier: "Mac14,12", displayName: "Mac mini (M2 Pro)", fastChargeTargetWatts: 100, peakLoadWatts: 100, supportsEPR140W: false, isDesktopMac: true),
        "Mac14,13": MacPowerProfile(modelIdentifier: "Mac14,13", displayName: "Mac Studio (M2 Max)", fastChargeTargetWatts: 100, peakLoadWatts: 140, supportsEPR140W: false, isDesktopMac: true),
        "Mac14,14": MacPowerProfile(modelIdentifier: "Mac14,14", displayName: "Mac Studio (M2 Ultra)", fastChargeTargetWatts: 100, peakLoadWatts: 220, supportsEPR140W: false, isDesktopMac: true),
        "Mac16,10": MacPowerProfile(modelIdentifier: "Mac16,10", displayName: "Mac mini (M4)", fastChargeTargetWatts: 65, peakLoadWatts: 65, supportsEPR140W: false, isDesktopMac: true),
        "Mac16,11": MacPowerProfile(modelIdentifier: "Mac16,11", displayName: "Mac mini (M4 Pro)", fastChargeTargetWatts: 100, peakLoadWatts: 120, supportsEPR140W: false, isDesktopMac: true)
    ]
}
