import ChargerCore
import Foundation

final class SMCHelperXPCService: NSObject, SMCHelperXPCProtocol {
    func executeCommand(_ args: [String], withReply reply: @escaping (Int32, String, String) -> Void) {
        let res = SMCHelperCommandExecutor.execute(args: args, client: .shared)
        reply(res.exitCode, res.stdout, res.stderr)
    }
}

final class SMCHelperDaemonDelegate: NSObject, NSXPCListenerDelegate {
    private let service = SMCHelperXPCService()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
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
