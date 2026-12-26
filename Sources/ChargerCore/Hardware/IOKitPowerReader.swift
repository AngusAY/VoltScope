import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

public final class IOKitPowerReader: @unchecked Sendable {
    private let smcClient: AppleSMCClient

    public init(smcClient: AppleSMCClient = .shared) {
        self.smcClient = smcClient
    }

    public func readSnapshot(customTargetWatts: Int? = nil) -> ChargerSnapshot {
        let modelId = MacPowerProfile.currentMacModelIdentifier()
        let profile = MacPowerProfile.lookup(modelIdentifier: modelId, customTargetWatts: customTargetWatts)
        var rawEntries: [RawRegistryEntry] = []

        // 1. AppleSmartBattery
        let smartBatteryProps = readFirstMatchingProperties(className: "AppleSmartBattery") ?? [:]
        let isExternalConnected = boolVal(smartBatteryProps["ExternalConnected"]) ?? false
        let isCharging = boolVal(smartBatteryProps["IsCharging"]) ?? false
        let bestAdapterIndex = intVal(smartBatteryProps["BestAdapterIndex"])

        // Adapters
        var primaryAdapter = parseAdapter(dictVal(smartBatteryProps["AdapterDetails"]))
        if primaryAdapter == nil || (primaryAdapter?.watts == 0 && isExternalConnected) {
            if let iopsDict = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
                primaryAdapter = parseAdapter(iopsDict)
            }
        }
        let rawAdapterArray = arrayVal(smartBatteryProps["AppleRawAdapterDetails"])
            .compactMap { parseAdapter(dictVal($0)) }

        // PortControllerInfo & FedDetails
        let portControllers = parsePortControllers(arrayVal(smartBatteryProps["PortControllerInfo"]))
        let fedDetails = parseFedDetails(arrayVal(smartBatteryProps["FedDetails"]))

        // 2. AppleChargerData (separate node or embedded ChargerData)
        let chargerNodeProps = readFirstMatchingProperties(className: "AppleChargerData") ?? [:]
        let chargerDataDict = dictVal(chargerNodeProps["ChargerData"]) ?? dictVal(smartBatteryProps["ChargerData"]) ?? [:]
        let powerTelemetryDict = dictVal(smartBatteryProps["PowerTelemetryData"]) ?? [:]
        let powerDistDict = dictVal(smartBatteryProps["PowerDistribution"]) ?? [:]

        let telemetry = LivePowerTelemetry(
            systemVoltageInMv: signedIntVal(powerTelemetryDict["SystemVoltageIn"]),
            systemCurrentInMa: signedIntVal(powerTelemetryDict["SystemCurrentIn"]),
            systemPowerInMw: signedIntVal(powerTelemetryDict["SystemPowerIn"]),
            systemLoadMw: signedIntVal(powerTelemetryDict["SystemLoad"]),
            systemEffectiveTotalLoadMw: signedIntVal(powerTelemetryDict["SystemEffectiveTotalLoad"]),
            batteryPowerMw: signedIntVal(powerTelemetryDict["BatteryPower"]),
            adapterEfficiencyLossMw: signedIntVal(powerTelemetryDict["AdapterEfficiencyLoss"]),
            wallEnergyEstimateMw: signedIntVal(powerTelemetryDict["WallEnergyEstimate"]),
            ipdInputPowerMw: signedIntVal(powerDistDict["IPDInputPower"]),
            ipdInputVoltageMv: signedIntVal(powerDistDict["IPDInputVoltage"]),
            ipdInputCurrentMa: signedIntVal(powerDistDict["IPDInputCurrent"]),
            chargerVbusMv: signedIntVal(chargerDataDict["ChargerVBUS"]),
            chargerIbusMa: signedIntVal(chargerDataDict["ChargerIBUS"]),
            chargerPowerMw: signedIntVal(chargerDataDict["ChargerPower"]),
            chargingVoltageMv: signedIntVal(chargerDataDict["ChargingVoltage"]),
            chargingCurrentMa: signedIntVal(chargerDataDict["ChargingCurrent"]),
            chargerEfficiencyPct: doubleVal(chargerDataDict["ChargerEfficiency"]).map { $0 > 100 ? $0 / 100.0 : $0 },
            chargerAccumulatedEfficiencyPct: doubleVal(chargerDataDict["ChargerAccumulatedEfficiency"]).map { $0 > 100 ? $0 / 100.0 : $0 },
            accumulatedWallEnergyRaw: (powerTelemetryDict["AccumulatedWallEnergyEstimate"] as? NSNumber)?.int64Value,
            accumulatedSystemEnergyRaw: (powerTelemetryDict["AccumulatedSystemEnergyConsumed"] as? NSNumber)?.int64Value,
            accumulatedAdapterLossRaw: (powerTelemetryDict["AccumulatedAdapterEfficiencyLoss"] as? NSNumber)?.int64Value,
            powerTelemetryErrorCount: intVal(powerTelemetryDict["PowerTelemetryErrorCount"])
        )

        let chargerHealth = ChargerHardwareHealth(
            slowChargingReason: uint32Val(chargerDataDict["SlowChargingReason"]) ?? 0,
            chargerInhibitReason: uint32Val(chargerDataDict["ChargerInhibitReason"]) ?? 0,
            notChargingReason: uint32Val(chargerDataDict["NotChargingReason"]) ?? 0,
            hwIlimBackoffReason: uint32Val(chargerDataDict["ChargerHwIlimBackoffReason"]) ?? 0,
            resetCounter: intVal(chargerDataDict["ChargerResetCounter"]) ?? 0,
            timeChargingThermallyLimitedSec: intVal(chargerDataDict["TimeChargingThermallyLimited"]) ?? 0
        )

        // 3. Battery Pack & Banks
        let packProps = readFirstMatchingProperties(className: "AppleSmartBatteryPack") ?? [:]
        let bankNodes = readAllMatchingProperties(className: "AppleSmartBatteryBank")
        let battery = parseBattery(smartBattery: smartBatteryProps, pack: packProps, banks: bankNodes)

        // 4. Ports, Cables & Power Sources (passing live adapter family for MagSafe 3 accuracy)
        let ports = readPortHardware(
            isExternalConnected: isExternalConnected,
            adapterFamilyCode: primaryAdapter?.familyCode ?? 0
        )

        // 5. AppleSMC Sensors (read-only, zero sudo)
        let smcSensors = smcClient.readSensors()

        // 6. System Power Assertions & Thermal State
        let assertions = readPowerAssertions()
        let thermal = mapThermalState(ProcessInfo.processInfo.thermalState)

        // 7. Raw Registry Summary Entries for Inspector
        collectRawEntries(from: smartBatteryProps, source: "AppleSmartBattery", into: &rawEntries)
        collectRawEntries(from: chargerDataDict, source: "AppleChargerData", into: &rawEntries)
        collectRawEntries(from: powerTelemetryDict, source: "PowerTelemetryData", into: &rawEntries)
        collectRawEntries(from: powerDistDict, source: "PowerDistribution", into: &rawEntries)
        collectSMCRawEntries(from: smcSensors, into: &rawEntries)

        return ChargerSnapshot(
            timestamp: Date(),
            macModel: modelId,
            macProfile: profile,
            isExternalConnected: isExternalConnected,
            isCharging: isCharging,
            adapter: (isExternalConnected || (primaryAdapter?.watts ?? 0) > 0) ? primaryAdapter : nil,
            allAdapters: rawAdapterArray,
            bestAdapterIndex: bestAdapterIndex,
            ports: ports,
            portControllers: portControllers,
            fedDetails: fedDetails,
            telemetry: telemetry,
            smcSensors: smcSensors,
            chargerHealth: chargerHealth,
            battery: battery,
            powerAssertions: assertions,
            thermalPressure: thermal,
            rawEntries: rawEntries
        )
    }

    // MARK: - IOKit Matching Helpers

    private func readFirstMatchingProperties(className: String) -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(className))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return propertiesFor(service)
    }

    private func readAllMatchingProperties(className: String) -> [(name: String, props: [String: Any])] {
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator)
        guard kr == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var results: [(String, [String: Any])] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let name = serviceName(service)
            if let props = propertiesFor(service) {
                results.append((name, props))
            }
        }
        return results
    }

    private func propertiesFor(_ service: io_registry_entry_t) -> [String: Any]? {
        var unmanaged: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0)
        guard kr == KERN_SUCCESS, let dict = unmanaged?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return dict
    }

    private func serviceName(_ service: io_registry_entry_t) -> String {
        var cName = [CChar](repeating: 0, count: 128)
        let kr = IORegistryEntryGetName(service, &cName)
        guard kr == KERN_SUCCESS else { return "Unknown" }
        let bytes = cName.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: - Parsers

    private func parseAdapter(_ dict: [String: Any]?) -> AdapterSnapshot? {
        guard let dict, !dict.isEmpty else { return nil }
        let watts = intVal(dict["Watts"]) ?? 0
        let current = intVal(dict["Current"]) ?? 0
        let voltage = intVal(dict["AdapterVoltage"]) ?? 0
        let family = uint32Val(dict["FamilyCode"]) ?? 0
        let hvcMenuRaw = arrayVal(dict["UsbHvcMenu"])
        let hvcMenu: [UsbHvcEntry] = hvcMenuRaw.enumerated().compactMap { idx, item in
            guard let d = dictVal(item) else { return nil }
            let mv = intVal(d["MaxVoltage"]) ?? 0
            let ma = intVal(d["MaxCurrent"]) ?? 0
            guard mv > 0 || ma > 0 else { return nil }
            return UsbHvcEntry(index: intVal(d["Index"]) ?? idx, maxVoltageMv: mv, maxCurrentMa: ma)
        }
        return AdapterSnapshot(
            watts: watts,
            currentMa: current,
            voltageMv: voltage,
            adapterID: intVal(dict["AdapterID"]),
            familyCode: family,
            familyName: USBPDDecoder.decodeFamilyCode(family),
            name: stringVal(dict["Name"]),
            manufacturer: stringVal(dict["Manufacturer"]),
            serialString: stringVal(dict["SerialString"]),
            model: stringVal(dict["Model"]),
            description: stringVal(dict["Description"]),
            fwVersion: stringVal(dict["FwVersion"]),
            hwVersion: stringVal(dict["HwVersion"]),
            adapterPowerTier: intVal(dict["AdapterPowerTier"]),
            pmuConfigurationMa: intVal(dict["PMUConfiguration"]),
            isWireless: boolVal(dict["IsWireless"]) ?? false,
            sharedSource: boolVal(dict["SharedSource"]) ?? false,
            usbHvcMenu: hvcMenu,
            usbHvcIndex: intVal(dict["UsbHvcHvcIndex"])
        )
    }

    private func parsePortControllers(_ array: [Any]) -> [PortControllerSnapshot] {
        array.enumerated().compactMap { idx, item in
            guard let d = dictVal(item) else { return nil }
            let rawPDOs = arrayVal(d["PortControllerPortPDO"]).compactMap { uint32Val($0) }
            let nPDOs = intVal(d["PortControllerNPDOs"]) ?? 0
            let nEprPDOs = intVal(d["PortControllerNEprPDOs"]) ?? 0
            let rdoRaw = uint32Val(d["PortControllerActiveContractRdo"]) ?? 0

            let nonZeroPDOs = rawPDOs.enumerated().compactMap { pos, raw -> DecodedPDO? in
                guard raw != 0 else { return nil }
                return USBPDDecoder.decodePDO(raw, position: pos + 1)
            }
            let decodedRDO = rdoRaw != 0 ? USBPDDecoder.decodeRDO(rdoRaw, pdos: nonZeroPDOs) : nil

            return PortControllerSnapshot(
                portIndex: idx,
                rawPDOs: rawPDOs,
                decodedPDOs: nonZeroPDOs,
                nPDOs: nPDOs,
                nEprPDOs: nEprPDOs,
                activeContractRdoRaw: rdoRaw,
                activeContractRdo: decodedRDO,
                capMismatch: intVal(d["PortControllerCapMismatch"]) ?? 0,
                hardResetCount: intVal(d["PortControllerHardResetCount"]) ?? 0,
                shortDetectCount: intVal(d["PortControllerShortDetectCount"]) ?? 0,
                electionFailReason: intVal(d["PortControllerElectionFailReason"]) ?? 0,
                loserReason: intVal(d["PortControllerLoserReason"]) ?? 0,
                i2cErrCount: intVal(d["PortControllerI2cErrCount"]) ?? 0,
                srdoRejectCount: intVal(d["PortControllerSrdoRejectCount"]) ?? 0,
                srdyRejectCount: intVal(d["PortControllerSrdyRejectCount"]) ?? 0,
                fwVersion: uint32Val(d["PortControllerFwVersion"]) ?? 0,
                attachCount: intVal(d["PortControllerAttachCount"]) ?? 0,
                detachCount: intVal(d["PortControllerDetachCount"]) ?? 0,
                maxPowerMw: intVal(d["PortControllerMaxPower"]) ?? 0,
                fetStatus: intVal(d["PortControllerFetStatus"]) ?? 0,
                pdState: intVal(d["PortControllerPDst"]) ?? 0,
                dnState: intVal(d["PortControllerDnSt"]) ?? 0,
                srcTypes: intVal(d["PortControllerSrcTypes"]) ?? 0,
                pwrRoleSwapCount: intVal(d["PortControllerPwrRoleSwapCount"]) ?? 0,
                pwrRoleSwapFailCount: intVal(d["PortControllerPwrRoleSwapFailCount"]) ?? 0,
                dataRoleSwapCount: intVal(d["PortControllerDataRoleSwapCount"]) ?? 0,
                dataRoleSwapFailCount: intVal(d["PortControllerDataRoleSwapFailCount"]) ?? 0,
                vdoFailCount: intVal(d["PortControllerVdoFailCount"]) ?? 0,
                inpFetEnFailCount: intVal(d["PortControllerInpFetEnFailCount"]) ?? 0,
                hvEnRecoveryCount: intVal(d["PortControllerHvEnRecoveryCount"]) ?? 0,
                stuckCmdCount: intVal(d["PortControllerStuckCmdCount"]) ?? 0
            )
        }
    }

    private func parseFedDetails(_ array: [Any]) -> [FedDetailSnapshot] {
        array.enumerated().compactMap { idx, item in
            guard let d = dictVal(item) else { return nil }
            return FedDetailSnapshot(
                portIndex: idx,
                pdSpecRevision: intVal(d["FedPdSpecRevision"]) ?? 0,
                dualRolePower: (intVal(d["FedDualRolePower"]) ?? 0) != 0,
                vendorID: UInt16(truncatingIfNeeded: intVal(d["FedVendorID"]) ?? 0),
                productID: UInt16(truncatingIfNeeded: intVal(d["FedProductID"]) ?? 0),
                portPowerRole: intVal(d["FedPortPowerRole"]) ?? 0,
                pwrPolicySt: intVal(d["FedPwrPolicySt"]) ?? 0,
                externalConnected: (intVal(d["FedExternalConnected"]) ?? 0) != 0
            )
        }
    }

    private func parseBattery(
        smartBattery: [String: Any],
        pack: [String: Any],
        banks: [(name: String, props: [String: Any])]
    ) -> BatteryDeepSnapshot {
        let sbData = dictVal(smartBattery["BatteryData"]) ?? [:]
        let packData = dictVal(pack["BatteryData"]) ?? [:]

        func pickInt(_ key: String) -> Int? {
            intVal(packData[key]) ?? intVal(sbData[key]) ?? intVal(smartBattery[key])
        }

        let tempRaw = pickInt("Temperature")
        let tempC: Double? = tempRaw.map { raw in
            // AppleSmartBattery Temperature is typically deci-Kelvin (e.g. 3015 = 301.5 K = 28.35 C)
            if raw > 2000 { return (Double(raw) / 10.0) - 273.15 }
            if raw > 150 { return Double(raw) / 10.0 }
            return Double(raw)
        }
        let vTempRaw = pickInt("VirtualTemperature")
        let vTempC: Double? = vTempRaw.map { raw in
            if raw > 2000 { return (Double(raw) / 10.0) - 273.15 }
            if raw > 150 { return Double(raw) / 10.0 }
            return Double(raw)
        }

        let mfgData = (packData["MfgData"] as? Data) ?? (sbData["MfgData"] as? Data)
        let cellVendor = BatteryMfgDecoder.decodeCellVendor(from: mfgData)

        let parsedBanks: [BatteryBankSnapshot] = banks.enumerated().map { idx, entry in
            let bd = dictVal(entry.props["BatteryData"]) ?? entry.props
            var raTable: [Int] = []
            for i in 0..<15 {
                let key = String(format: "Ra%02d", i)
                if let val = intVal(bd[key]) {
                    raTable.append(val)
                }
            }
            let lifetime = dictVal(bd["LifetimeData"])
            return BatteryBankSnapshot(
                bankIndex: idx + 1,
                cellVoltageMv: intVal(bd["CellVoltage"]),
                qmaxMah: intVal(bd["Qmax"]),
                weightedRaMOhm: intVal(bd["WeightedRa"]),
                chemicalWeightedRaMOhm: intVal(bd["ChemicalWeightedRa"]),
                raTableMOhm: raTable,
                timeAtHighSocSec: intVal(lifetime?["TimeAtHighSoc"])
            )
        }

        let ltDict = dictVal(packData["LifetimeData"]) ?? dictVal(sbData["LifetimeData"])
        let lifetime: BatteryLifetimeSnapshot? = ltDict.map { d in
            func ltTemp(_ k: String) -> Double? {
                guard let v = intVal(d[k]) else { return nil }
                if v > 2000 { return (Double(v) / 10.0) - 273.15 }
                if v > 120 { return Double(v) / 10.0 }
                return Double(v)
            }
            return BatteryLifetimeSnapshot(
                totalOperatingTimeMin: intVal(d["TotalOperatingTime"]),
                minTempC: ltTemp("MinimumTemperature"),
                avgTempC: ltTemp("AverageTemperature"),
                maxTempC: ltTemp("MaximumTemperature"),
                maxChargeCurrentMa: signedIntVal(d["MaximumChargeCurrent"]),
                maxDischargeCurrentMa: signedIntVal(d["MaximumDischargeCurrent"]),
                maxPackVoltageMv: intVal(d["MaximumPackVoltage"]),
                minPackVoltageMv: intVal(d["MinimumPackVoltage"])
            )
        }

        let idealCRateRaw = doubleVal(packData["IdealCRate"]) ?? doubleVal(sbData["IdealCRate"])
        let idealCRate = idealCRateRaw.map { $0 > 10 ? $0 / 100.0 : $0 }

        func validMinutes(_ raw: Int?) -> Int? {
            guard let raw, raw > 0, raw < 60000 else { return nil }
            return raw
        }

        let liveBatPowerMw = signedIntVal(packData["BatteryPower"]) ?? signedIntVal(sbData["BatteryPower"])
        let timeRem = validMinutes(intVal(smartBattery["TimeRemaining"])) ?? validMinutes(intVal(sbData["AvgTimeToEmpty"]))
        let timeFull = validMinutes(intVal(smartBattery["AvgTimeToFull"])) ?? validMinutes(intVal(sbData["AvgTimeToFull"]))
        let timeEmpty = validMinutes(intVal(smartBattery["AvgTimeToEmpty"])) ?? validMinutes(intVal(sbData["AvgTimeToEmpty"]))
        let deadBoot = smartBattery["DeadBatteryBootData"] != nil

        return BatteryDeepSnapshot(
            socMacOS: intVal(smartBattery["CurrentCapacity"]) ?? intVal(sbData["CurrentCapacity"]) ?? 0,
            socHardware: intVal(packData["StateOfCharge"]) ?? intVal(sbData["StateOfCharge"]),
            designCapacityMah: pickInt("DesignCapacity") ?? 0,
            nominalChargeCapacityMah: pickInt("NominalChargeCapacity"),
            rawMaxCapacityMah: pickInt("AppleRawMaxCapacity") ?? pickInt("FullChargeCapacity") ?? 0,
            rawCurrentCapacityMah: pickInt("AppleRawCurrentCapacity") ?? pickInt("RemainingCapacity") ?? 0,
            voltageMv: intVal(smartBattery["Voltage"]) ?? intVal(sbData["Voltage"]),
            amperageMa: signedIntVal(smartBattery["Amperage"]),
            instantAmperageMa: signedIntVal(smartBattery["InstantAmperage"]),
            batteryPowerMw: liveBatPowerMw,
            cycleCount: pickInt("CycleCount") ?? 0,
            designCycleCount: pickInt("DesignCycleCount9C"),
            temperatureC: tempC,
            virtualTemperatureC: vTempC,
            idealCRate: idealCRate,
            deviceName: stringVal(smartBattery["DeviceName"]) ?? stringVal(packData["DeviceName"]),
            serialNumber: stringVal(smartBattery["Serial"]) ?? stringVal(packData["Serial"]),
            chemID: pickInt("ChemID"),
            gasGaugeFirmwareVersion: pickInt("GasGaugeFirmwareVersion"),
            cellVendor: cellVendor,
            manufactureDate: BatteryMfgDecoder.decodeManufactureDate(pickInt("ManufactureDate")),
            dateOfFirstUse: BatteryMfgDecoder.decodeManufactureDate(pickInt("DateOfFirstUse")),
            dailyMinSoc: pickInt("DailyMinSoc"),
            dailyMaxSoc: pickInt("DailyMaxSoc"),
            cellDisconnectCount: pickInt("BatteryCellDisconnectCount"),
            permanentFailureStatus: pickInt("PermanentFailureStatus"),
            faultType: pickInt("FaultType"),
            shutdownReason: pickInt("BatteryShutdownReason"),
            timeRemainingMin: timeRem,
            avgTimeToFullMin: timeFull,
            avgTimeToEmptyMin: timeEmpty,
            trueRemainingCapacityMah: pickInt("TrueRemainingCapacity"),
            absoluteCapacityMah: pickInt("AbsoluteCapacity"),
            bootVoltageMv: intVal(smartBattery["BootVoltage"]),
            fullyCharged: boolVal(smartBattery["FullyCharged"]) ?? boolVal(sbData["FullyCharged"]),
            externalChargeCapable: boolVal(smartBattery["ExternalChargeCapable"]),
            atCriticalLevel: boolVal(smartBattery["AtCriticalLevel"]),
            hasDeadBatteryBootData: deadBoot,
            banks: parsedBanks,
            lifetime: lifetime
        )
    }

    private func readAllPortPowerSourcesByDescription() -> [String: (hasActivePowerIn: Bool, sources: [PowerSourceSnapshot])] {
        var result: [String: (Bool, [PowerSourceSnapshot])] = [:]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPort"), &iterator) == KERN_SUCCESS else {
            return result
        }
        defer { IOObjectRelease(iterator) }

        while case let portService = IOIteratorNext(iterator), portService != 0 {
            defer { IOObjectRelease(portService) }
            guard let portProps = propertiesFor(portService) else { continue }
            let desc = stringVal(portProps["PortDescription"]) ?? serviceName(portService)

            var childIter: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(portService, kIOServicePlane, &childIter) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(childIter) }

            var sources: [PowerSourceSnapshot] = []
            var hasWinningPowerIn = false

            while case let child = IOIteratorNext(childIter), child != 0 {
                defer { IOObjectRelease(child) }
                if IOObjectConformsTo(child, "IOPortFeaturePowerIn") != 0 {
                    var grandIter: io_iterator_t = 0
                    if IORegistryEntryGetChildIterator(child, kIOServicePlane, &grandIter) == KERN_SUCCESS {
                        defer { IOObjectRelease(grandIter) }
                        while case let src = IOIteratorNext(grandIter), src != 0 {
                            defer { IOObjectRelease(src) }
                            let srcName = serviceName(src)
                            let srcProps = propertiesFor(src) ?? [:]
                            let winning = srcProps["WinningPowerSourceOption"].map { "\($0)" }
                            if srcName.contains("[*]") || winning != nil || (boolVal(srcProps["Active"]) == true) {
                                hasWinningPowerIn = true
                            }
                            sources.append(PowerSourceSnapshot(
                                name: stringVal(srcProps["PowerSourceName"]) ?? srcName,
                                priority: intVal(srcProps["Priority"]),
                                optionsSummary: arrayVal(srcProps["PowerSourceOptions"]).map { "\($0)" },
                                winningOption: winning
                            ))
                        }
                    }
                }
            }
            if !sources.isEmpty || hasWinningPowerIn {
                result[desc] = (hasWinningPowerIn, sources)
            }
        }
        return result
    }

    private func readPortHardware(isExternalConnected: Bool = false, adapterFamilyCode: UInt32 = 0) -> [PortHardwareSnapshot] {
        var ports: [PortHardwareSnapshot] = []
        let ioPorts = readAllMatchingProperties(className: "IOPort")
        let tc10 = readAllMatchingProperties(className: "AppleTCControllerType10")
        let tc11 = readAllMatchingProperties(className: "AppleTCControllerType11")
        let ccStates = readAllMatchingProperties(className: "IOPortTransportStateCC")
        let perPortPower = readAllPortPowerSourcesByDescription()

        if !ioPorts.isEmpty {
            let tcAll = tc10 + tc11
            for entry in ioPorts {
                let props = entry.props
                let desc = stringVal(props["PortDescription"]) ?? entry.name
                let portTypeCode = intVal(props["PortType"]) ?? 0
                let pType: String
                switch portTypeCode {
                case 2: pType = "USB-C"
                case 17: pType = "MagSafe 3"
                case 6: pType = "HDMI"
                case 11: pType = "SD Card"
                default:
                    if desc.localizedCaseInsensitiveContains("MagSafe") { pType = "MagSafe 3" }
                    else if desc.localizedCaseInsensitiveContains("USB-C") { pType = "USB-C" }
                    else if desc.localizedCaseInsensitiveContains("HDMI") { pType = "HDMI" }
                    else if desc.localizedCaseInsensitiveContains("SD") { pType = "SD Card" }
                    else { pType = "Port" }
                }

                // Match CC transport state strictly by exact PortDescription prefix
                let cc = ccStates.first(where: {
                    (stringVal($0.props["TransportDescription"]) ?? "").hasPrefix(desc + "/")
                })?.props ?? [:]

                // Match AppleTCController strictly by PortDescription / node name (never unsorted index!)
                let tcProps = tcAll.first(where: {
                    (stringVal($0.props["PortDescription"]) == desc) || ($0.name == desc)
                })?.props ?? [:]

                let transportsActive = stringArrayVal(props["TransportsActive"] ?? cc["TransportsActive"])
                let transportsSupported = stringArrayVal(props["TransportsSupported"] ?? cc["TransportsSupported"])
                let orientation = CableAndUSBReader.decodePlugOrientation(props["PlugOrientation"] ?? cc["PlugOrientation"])
                let ccActive = boolVal(cc["Active"]) ?? false
                let magSafeLive = (pType == "MagSafe 3" && isExternalConnected && adapterFamilyCode == 0xE000400C)
                let portPowerInfo = perPortPower[desc]
                let hasPowerIn = isExternalConnected && ((portPowerInfo?.hasActivePowerIn ?? false) || magSafeLive)
                let active = ccActive
                    || !transportsActive.isEmpty
                    || (orientation != nil && orientation != "Unplugged")
                    || hasPowerIn

                // Only expose live Pin Configuration when the port is actually active (IORegistry caches last cable's mux)
                let pinDict = active ? (dictVal(props["Pin Configuration"]) ?? dictVal(tcProps["Pin Configuration"]) ?? dictVal(cc["Pin Configuration"])) : nil
                let pinConfig: PinConfigurationSnapshot? = pinDict.map { pd in
                    PinConfigurationSnapshot(
                        tx1: CableAndUSBReader.decodePinRole(pd["tx1"]),
                        tx2: CableAndUSBReader.decodePinRole(pd["tx2"]),
                        rx1: CableAndUSBReader.decodePinRole(pd["rx1"]),
                        rx2: CableAndUSBReader.decodePinRole(pd["rx2"]),
                        sbu1: CableAndUSBReader.decodePinRole(pd["sbu1"]),
                        sbu2: CableAndUSBReader.decodePinRole(pd["sbu2"])
                    )
                }

                let portSources = active ? (portPowerInfo?.sources ?? []) : []
                let authDesc = stringVal(cc["AuthenticationStatusDescription"]) ?? stringVal(props["AuthenticationStatusDescription"])
                let portAuth: Bool? = active ? {
                    if let d = authDesc {
                        let lower = d.lowercased()
                        if lower.contains("pass") || lower.contains("auth") && !lower.contains("not") && !lower.contains("fail") {
                            return true
                        }
                        if lower.contains("fail") || lower.contains("unauth") {
                            return false
                        }
                    }
                    return boolVal(props["IOAccessoryManagerPortAuthentication"])
                }() : nil

                ports.append(PortHardwareSnapshot(
                    id: desc,
                    name: desc,
                    portType: pType,
                    active: active,
                    hasActivePowerIn: hasPowerIn,
                    powerSources: portSources,
                    activeCable: active ? (boolVal(props["ActiveCable"]) ?? boolVal(cc["ActiveCable"])) : nil,
                    opticalCable: active ? (boolVal(props["OpticalCable"]) ?? boolVal(cc["OpticalCable"])) : nil,
                    plugOrientation: active ? (orientation ?? (magSafeLive ? "Magnetic (MagSafe 3)" : nil)) : "Unplugged",
                    pinConfiguration: pinConfig,
                    displayPortPinAssignment: active ? (stringVal(props["DisplayPortPinAssignment"]) ?? stringVal(cc["DisplayPortPinAssignment"])) : nil,
                    transportsActive: transportsActive,
                    transportsSupported: transportsSupported,
                    usbSuperSpeedActive: active ? boolVal(props["IOAccessoryUSBSuperSpeedActive"]) : nil,
                    portAuthenticated: portAuth,
                    authenticationStatus: authDesc,
                    overcurrentCount: intVal(tcProps["Overcurrent Count"]) ?? intVal(props["Overcurrent Count"]),
                    plugEventCount: intVal(tcProps["Plug Event Count"]) ?? intVal(props["Plug Event Count"]),
                    fwVersion: stringVal(tcProps["FW Version"]) ?? intVal(tcProps["FW Version"]).map { String(format: "0x%X", $0) }
                ))
            }

            // Deterministic physical Mac order: MagSafe 3, USB-C@1..N, HDMI, SD Card
            ports.sort { lhs, rhs in
                let rank: (PortHardwareSnapshot) -> (Int, String) = { p in
                    switch p.portType {
                    case "MagSafe 3": return (0, p.name)
                    case "USB-C": return (1, p.name)
                    case "HDMI": return (2, p.name)
                    case "SD Card": return (3, p.name)
                    default: return (4, p.name)
                    }
                }
                return rank(lhs) < rank(rhs)
            }
        } else {
            // Graceful fallback for older Intel Macs without IOPort
            let genericPorts = readAllMatchingProperties(className: "IOPortFeaturePowerIn")
            for (idx, entry) in genericPorts.enumerated() {
                ports.append(PortHardwareSnapshot(
                    id: "IOPort-\(idx + 1)",
                    name: entry.name,
                    portType: entry.name.localizedCaseInsensitiveContains("magsafe") ? "MagSafe" : "USB-C",
                    active: boolVal(entry.props["Active"]) ?? false
                ))
            }
        }
        return ports
    }

    private func readPowerAssertions() -> [PowerAssertionInfo] {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let dict = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return []
        }
        var results: [PowerAssertionInfo] = []
        for (pidNum, list) in dict {
            let pid = pidNum.int32Value
            for item in list {
                let proc = (item["Process Name"] as? String) ?? "PID \(pid)"
                let type = (item["AssertType"] as? String) ?? "Unknown"
                let name = (item["AssertName"] as? String) ?? ""
                let level = intVal(item["AssertionTrue"]) ?? 255
                results.append(PowerAssertionInfo(pid: pid, processName: proc, assertionType: type, assertionName: name, level: level))
            }
        }
        return results.sorted { $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending }
    }

    private func mapThermalState(_ state: ProcessInfo.ThermalState) -> ThermalPressureLevel {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    // MARK: - Raw Entries Collector

    private func collectRawEntries(from dict: [String: Any], source: String, into list: inout [RawRegistryEntry]) {
        for key in dict.keys.sorted() {
            guard let val = dict[key] else { continue }
            if val is [String: Any] || val is [Any] { continue }
            list.append(RawRegistryEntry(source: source, key: key, value: "\(val)"))
        }
    }

    private func collectSMCRawEntries(from smc: SMCSensorSnapshot, into list: inout [RawRegistryEntry]) {
        let pairs: [(String, String?)] = [
            ("TB0T", smc.batteryTemp0C.map { String(format: "%.2f °C", $0) }),
            ("TB1T", smc.batteryTemp1C.map { String(format: "%.2f °C", $0) }),
            ("TB2T", smc.batteryTemp2C.map { String(format: "%.2f °C", $0) }),
            ("PDTR", smc.dcInWatts.map { String(format: "%.2f W", $0) }),
            ("PSTR", smc.systemTotalWatts.map { String(format: "%.2f W", $0) }),
            ("VD0R", smc.dcInVolts.map { String(format: "%.3f V", $0) }),
            ("ID0R", smc.dcInAmps.map { String(format: "%.3f A", $0) }),
            ("BC1V", smc.bank1Volts.map { String(format: "%.3f V", $0) }),
            ("BC2V", smc.bank2Volts.map { String(format: "%.3f V", $0) }),
            ("BC3V", smc.bank3Volts.map { String(format: "%.3f V", $0) }),
            ("CHIE", smc.chieRaw.map { String(format: "0x%02X", $0) }),
            ("ACLC", smc.aclcRaw.map { String(format: "0x%02X", $0) }),
            ("CH0R", smc.ch0rRaw.map { String(format: "0x%08X", $0) })
        ]
        for (k, v) in pairs {
            if let v {
                list.append(RawRegistryEntry(source: "AppleSMC", key: k, value: v))
            }
        }
    }

    // MARK: - Safe Type Conversions

    private func dictVal(_ any: Any?) -> [String: Any]? { any as? [String: Any] }
    private func arrayVal(_ any: Any?) -> [Any] { (any as? [Any]) ?? [] }
    private func stringVal(_ any: Any?) -> String? { any as? String }
    private func boolVal(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        return nil
    }
    private func intVal(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        return nil
    }
    private func signedIntVal(_ any: Any?) -> Int? {
        if let n = any as? NSNumber {
            let signed64 = Int64(bitPattern: n.uint64Value)
            return Int(clamping: signed64)
        }
        return any as? Int
    }
    private func uint32Val(_ any: Any?) -> UInt32? {
        if let n = any as? NSNumber {
            return UInt32(truncatingIfNeeded: n.uint64Value)
        }
        if let i = any as? Int {
            return UInt32(truncatingIfNeeded: i)
        }
        return nil
    }
    private func doubleVal(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }
    private func stringArrayVal(_ any: Any?) -> [String] {
        if let arr = any as? [String] { return arr }
        if let arr = any as? [Any] { return arr.map { "\($0)" } }
        return []
    }
}
