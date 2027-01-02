import ChargerCore
import Darwin
import Foundation
import Security

final class SMCHelperXPCService: NSObject, SMCHelperXPCProtocol {
    func executeCommand(_ args: [String], withReply reply: @escaping (Int32, String, String) -> Void) {
        let res = SMCHelperCommandExecutor.execute(args: args, client: .shared)
        reply(res.exitCode, res.stdout, res.stderr)
    }
}

final class SMCHelperDaemonDelegate: NSObject, NSXPCListenerDelegate {
    private let service = SMCHelperXPCService()
    private static let allowedIdentifiers: Set<String> = [
        "com.voltscope.app",
        "com.voltscope.VoltScope",
        "VoltScope",
    ]

    private static func selfTeamIdentifier() -> String? {
        var selfCode: SecCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let code = selfCode else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let sCode = staticCode else { return nil }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(sCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else { return nil }
        return info[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private static func executablePath(for pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        return String(cString: buf)
    }

    private static func verifyClient(_ connection: NSXPCConnection) -> Bool {
        let pid = connection.processIdentifier
        guard pid > 0 else { return false }

        var guestCode: SecCode?
        let attrs = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &guestCode) == errSecSuccess,
              let code = guestCode else {
            return false
        }
        guard SecCodeCheckValidity(code, [], nil) == errSecSuccess else {
            return false
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let sCode = staticCode else {
            return false
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(sCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let identifier = info[kSecCodeInfoIdentifier as String] as? String,
              allowedIdentifiers.contains(identifier) else {
            return false
        }

        // If the daemon is Developer ID signed, pin the client strictly to the same Team ID.
        if let expectedTeam = selfTeamIdentifier(), !expectedTeam.isEmpty {
            guard let clientTeam = info[kSecCodeInfoTeamIdentifier as String] as? String,
                  clientTeam == expectedTeam else {
                return false
            }
            return true
        }

        // For ad-hoc builds without a Team ID, require the connecting binary to live in the same .app bundle
        // or under /Applications/VoltScope.app.
        guard let clientPath = executablePath(for: pid) else { return false }
        let daemonPath = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        if let appRange = daemonPath.range(of: ".app/") {
            let appRoot = String(daemonPath[..<appRange.upperBound])
            return clientPath.hasPrefix(appRoot)
        }
        return clientPath.hasPrefix("/Applications/VoltScope.app/")
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        guard Self.verifyClient(newConnection) else {
            fputs("voltscope-smc: rejected unauthorized XPC client pid=\(newConnection.processIdentifier)\n", stderr)
            return false
        }
        newConnection.exportedInterface = NSXPCInterface(with: SMCHelperXPCProtocol.self)
        newConnection.exportedObject = service
        newConnection.resume()
        return true
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--daemon" {
    let delegate = SMCHelperDaemonDelegate()
    let listener = NSXPCListener(machServiceName: SMCHelperDaemonConfig.machServiceName)
    listener.delegate = delegate
    listener.resume()
    dispatchMain()
}

let result = SMCHelperCommandExecutor.execute(args: args, client: .shared)
if !result.stdout.isEmpty {
    print(result.stdout)
}
if !result.stderr.isEmpty {
    fputs(result.stderr + "\n", stderr)
}
exit(result.exitCode)
