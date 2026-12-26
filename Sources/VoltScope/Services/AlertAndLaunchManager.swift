import AppKit
import ChargerCore
import Foundation
import ServiceManagement
import UserNotifications

@MainActor
public final class AlertAndLaunchManager {
    public static let shared = AlertAndLaunchManager()
    private var lastAlertTimestamps: [String: Date] = [:]

    private init() {}

    // MARK: - Launch at Login

    public var isLaunchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func setLaunchAtLogin(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Notifications

    public func requestNotificationPermission() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    public func postAlertIfAllowed(key: String, title: String, body: String, cooldownSec: TimeInterval = 300) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let now = Date()
        if let last = lastAlertTimestamps[key], now.timeIntervalSince(last) < cooldownSec {
            return
        }
        lastAlertTimestamps[key] = now

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: "voltscope-\(key)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - Clipboard & Save Panel

    public func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    public func saveTextFile(defaultFilename: String, content: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultFilename
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
