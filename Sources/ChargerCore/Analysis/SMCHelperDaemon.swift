import Foundation
import ServiceManagement

public enum SMCHelperDaemonConfig {
    public static let machServiceName = "com.voltscope.smc-helper"
    public static let plistName = "com.voltscope.smc-helper.plist"
}

@objc public protocol SMCHelperXPCProtocol {
    func executeCommand(_ args: [String], withReply reply: @escaping (Int32, String, String) -> Void)
}

/// Executes fixed, allowlisted `voltscope-smc` subcommands without arbitrary key writes.
public enum SMCHelperCommandExecutor {
    private struct SMCStatusOutput: Codable {
        let runningAsRoot: Bool
        let sensors: SMCSensorSnapshot
        let capabilities: SMCChargeControlCapabilities
    }

    private struct SMCActionOutput: Codable {
        let ok: Bool
        let command: String
        let detail: String
    }

    private static func encodeJSON<T: Encodable>(_ value: T) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(value), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public static func execute(
        args: [String],
        client: AppleSMCClient = .shared
    ) -> (exitCode: Int32, stdout: String, stderr: String) {
        guard let subcommand = args.first else {
            return (0, usageText, "")
        }
        let wantsJSON = args.contains("--json")

        switch subcommand {
        case "probe":
            let caps = client.probeChargeControlCapabilities()
            if wantsJSON {
                return (0, encodeJSON(caps), "")
            }
            var lines = ["AppleSMC Probe (root=\(caps.runningAsRoot))", caps.summary]
            for k in caps.keys {
                let status = k.exists ? (k.isWritableAttribute ? "RW" : "RO/Gated") : "ABSENT"
                lines.append(String(
                    format: "  %-4@  %-8@  size=%d  type=%-4@  val=%@  (%@)",
                    k.key as NSString, status as NSString, k.dataSize, k.dataType as NSString, k.currentHex ?? "—", k.note
                ))
            }
            return (0, lines.joined(separator: "\n"), "")

        case "status":
            let sensors = client.readSensors()
            let caps = client.probeChargeControlCapabilities()
            if wantsJSON {
                return (0, encodeJSON(SMCStatusOutput(runningAsRoot: caps.runningAsRoot, sensors: sensors, capabilities: caps)), "")
            }
            var lines = ["AppleSMC Status (available=\(sensors.available), root=\(caps.runningAsRoot))"]
            if let t0 = sensors.batteryTemp0C, let t1 = sensors.batteryTemp1C, let t2 = sensors.batteryTemp2C {
                lines.append(String(format: "  Battery Temps: TB0T=%.1f°C  TB1T=%.1f°C  TB2T=%.1f°C", t0, t1, t2))
            }
            if let p = sensors.systemTotalWatts {
                lines.append(String(format: "  System Total (PSTR): %.2f W", p))
            }
            if let d = sensors.dcInWatts {
                lines.append(String(format: "  DC-In (PDTR): %.2f W", d))
            }
            lines.append("  Capabilities: \(caps.summary)")
            return (0, lines.joined(separator: "\n"), "")

        case "inhibit":
            guard args.count >= 2, (args[1] == "on" || args[1] == "off") else {
                return (2, "", "Usage: voltscope-smc inhibit on|off [--target <40-100>]")
            }
            let enable = (args[1] == "on")
            var targetPct = 80
            if let idx = args.firstIndex(of: "--target"), idx + 1 < args.count, let parsed = Int(args[idx + 1]) {
                targetPct = min(100, max(40, parsed))
            }
            do {
                let keyUsed = try client.setChargeInhibit(enable, bclmTargetPct: targetPct)
                let msg = keyUsed == "BCLM"
                    ? "Set BCLM charge limit = \(enable ? "\(targetPct)%" : "100%")"
                    : "Set \(keyUsed) charge inhibit = \(enable ? "ON" : "OFF")"
                return (0, wantsJSON ? encodeJSON(SMCActionOutput(ok: true, command: "inhibit", detail: msg)) : msg, "")
            } catch {
                return (1, "", "Error: \(error.localizedDescription)")
            }

        case "discharge":
            guard args.count >= 2, (args[1] == "on" || args[1] == "off") else {
                return (2, "", "Usage: voltscope-smc discharge on|off")
            }
            let enable = (args[1] == "on")
            do {
                try client.setForceDischarge(enable)
                let msg = "Set CHIE force discharge = \(enable ? "ON (0x08)" : "OFF (0x00)")"
                return (0, wantsJSON ? encodeJSON(SMCActionOutput(ok: true, command: "discharge", detail: msg)) : msg, "")
            } catch {
                return (1, "", "Error: \(error.localizedDescription)")
            }

        case "magsafe-led":
            guard args.count >= 2, let mode = AppleSMCClient.MagSafeLEDMode(rawValue: args[1].lowercased()) else {
                return (2, "", "Usage: voltscope-smc magsafe-led auto|green|amber|off")
            }
            do {
                try client.setMagSafeLED(mode)
                let msg = "Set ACLC MagSafe LED = \(mode.rawValue)"
                return (0, wantsJSON ? encodeJSON(SMCActionOutput(ok: true, command: "magsafe-led", detail: msg)) : msg, "")
            } catch {
                return (1, "", "Error: \(error.localizedDescription)")
            }

        case "reset":
            let keys = client.resetAllChargeOverrides()
            let msg = keys.isEmpty
                ? "No writable SMC override keys were reset (run with sudo if privileged keys are active)."
                : "Reset SMC overrides: \(keys.joined(separator: ", "))"
            return (
                keys.isEmpty ? 1 : 0,
                wantsJSON ? encodeJSON(SMCActionOutput(ok: !keys.isEmpty, command: "reset", detail: msg)) : msg,
                keys.isEmpty ? msg : ""
            )

        case "--help", "-h", "help":
            return (0, usageText, "")

        default:
            return (2, "", "Unknown subcommand: \(subcommand)\n\(usageText)")
        }
    }

    public static let usageText = """
    voltscope-smc — VoltScope AppleSMC Helper (80-byte C-ABI)

    Usage:
      voltscope-smc probe [--json]
      voltscope-smc status [--json]
      voltscope-smc inhibit on|off [--target <40-100>]
      voltscope-smc discharge on|off
      voltscope-smc magsafe-led auto|green|amber|off
      voltscope-smc reset
      voltscope-smc --daemon
    """
}

/// Client bridge for the optional SMAppService privileged LaunchDaemon (`com.voltscope.smc-helper`).
public enum SMCHelperXPCClient {
    public static var serviceStatus: SMAppService.Status {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return .notFound }
        return SMAppService.daemon(plistName: SMCHelperDaemonConfig.plistName).status
    }

    public static var isEnabled: Bool {
        serviceStatus == .enabled
    }

    public static var statusDescription: String {
        switch serviceStatus {
        case .enabled: return "Enabled (Zero-Prompt XPC Active)"
        case .requiresApproval: return "Requires Approval in System Settings → Login Items"
        case .notRegistered: return "Not Installed (Using Admin Prompt Fallback)"
        case .notFound: return "App Bundle Required (Using Admin Prompt Fallback)"
        @unknown default: return "Unavailable"
        }
    }

    public static func registerDaemon() -> String? {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return "Build and launch VoltScope.app to install the privileged SMC helper daemon."
        }
        do {
            try SMAppService.daemon(plistName: SMCHelperDaemonConfig.plistName).register()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public static func unregisterDaemon() -> String? {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        do {
            try SMAppService.daemon(plistName: SMCHelperDaemonConfig.plistName).unregister()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Attempts to execute a command via the registered privileged LaunchDaemon.
    /// Returns `nil` when the daemon is unavailable so callers can cleanly fall back to `osascript`.
    public static func executeIfAvailable(
        args: [String],
        timeoutSec: TimeInterval = 4.0
    ) -> (exitCode: Int32, stdout: String, stderr: String)? {
        guard isEnabled else { return nil }

        let connection = NSXPCConnection(machServiceName: SMCHelperDaemonConfig.machServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: SMCHelperXPCProtocol.self)

        final class ReplyBox: @unchecked Sendable {
            let lock = NSLock()
            var result: (Int32, String, String)?
            var completed = false
        }

        let box = ReplyBox()
        let sem = DispatchSemaphore(value: 0)

        let finish: ((Int32, String, String)?) -> Void = { value in
            box.lock.lock()
            let shouldSignal = !box.completed
            if shouldSignal {
                box.result = value
                box.completed = true
            }
            box.lock.unlock()
            if shouldSignal { sem.signal() }
        }

        connection.invalidationHandler = { finish(nil) }
        connection.interruptionHandler = { finish(nil) }
        connection.resume()
        defer { connection.invalidate() }

        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
            finish(nil)
        }) as? SMCHelperXPCProtocol else {
            return nil
        }

        proxy.executeCommand(args) { code, stdout, stderr in
            finish((code, stdout, stderr))
        }

        _ = sem.wait(timeout: .now() + timeoutSec)
        box.lock.lock()
        let finalResult = box.result
        box.lock.unlock()
        return finalResult
    }
}
