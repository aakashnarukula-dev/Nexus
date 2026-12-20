import AppKit
import AVFoundation

/// Requests only permissions chosen by the user; macOS handles file and automation prompts on demand.
@MainActor
enum PermissionsDialog {
    static let shownKey = "permissionsIntroductionShown"

    static func showIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: shownKey) else { return }
        show()
    }

    static func show() {
        let microphone = NSButton(checkboxWithTitle: "Microphone — for voice input in terminal programs", target: nil, action: nil)
        let stack = NSStackView(views: [microphone])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        let alert = NSAlert()
        alert.window.appearance = NSAppearance(named: .darkAqua)
        alert.messageText = "Nexus permissions"
        alert.informativeText = "Choose any permissions to request now. macOS asks for access to protected folders or other apps when a terminal program needs it. You can change permissions in System Settings later."
        alert.accessoryView = stack
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        let result = alert.runModal()
        UserDefaults.standard.set(true, forKey: shownKey)
        guard result == .alertFirstButtonReturn else { return }
        if microphone.state == .on {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }
}
