import Foundation
import Testing
@testable import ChargerCore

@Suite("Live Read-Only IOKit & AppleSMC Smoke Tests")
struct LiveIOKitSmokeTests {
    private static var isCI: Bool {
        ProcessInfo.processInfo.environment["CI"] != nil
    }

    @Test("IOKitPowerReader reads live Mac hardware without sudo")
    func liveIOKitRead() {
        let reader = IOKitPowerReader()
        let snap = reader.readSnapshot()

        #expect(!snap.macModel.isEmpty)
        #expect(snap.macProfile.fastChargeTargetWatts >= 20)
        if !Self.isCI && !snap.macProfile.isDesktopMac {
            #expect(snap.battery.designCapacityMah > 0)
            #expect(snap.battery.cycleCount >= 0)
            #expect(!snap.portControllers.isEmpty)
        }
        if !Self.isCI {
            #expect(!snap.rawEntries.isEmpty)
        }
    }

    @Test("AppleSMCClient 80-byte C-ABI reads sensors & probes charge keys cleanly")
    func liveSMCSmoke() {
        let smc = AppleSMCClient.shared
        let sensors = smc.readSensors()
        if !Self.isCI {
            #expect(sensors.available == true)
            #expect(sensors.systemTotalWatts != nil || sensors.batteryTemp0C != nil)

            let caps = smc.probeChargeControlCapabilities()
            #expect(!caps.keys.isEmpty)
        }

        // Fans (graceful on fanless MacBook Airs as well as dual-fan MacBook Pros)
        let fans = smc.readFans()
        for fan in fans {
            #expect(fan.maxRPM >= 1)
        }
    }

    @Test("Live pmset power log, zero-fork libproc processes, and IOPort integer decoding succeed without sudo")
    func liveExtendedReadersSmoke() {
        let reader = IOKitPowerReader()
        let snap = reader.readSnapshot()
        if !Self.isCI {
            #expect(!snap.ports.isEmpty)
        }

        let log = PowerLogReader.readLivePowerLog(currentSoc: snap.battery.socMacOS, isOnAC: snap.isExternalConnected)
        #expect(log.buckets.count == 48)

        let firstProcs = ProcessAndSystemPowerReader.readTopProcesses(
            systemWatts: max(10, snap.liveSystemLoadWatts),
            assertions: snap.powerAssertions,
            limit: 5
        )
        #expect(!firstProcs.isEmpty)

        // Second call exercises the zero-fork libproc delta sampler
        usleep(70_000)
        let secondProcs = ProcessAndSystemPowerReader.readTopProcesses(
            systemWatts: max(10, snap.liveSystemLoadWatts),
            assertions: snap.powerAssertions,
            limit: 5
        )
        #expect(!secondProcs.isEmpty)
    }
}
