package enum Permission: String, CaseIterable {
    case control = "Accessibility", screen = "ScreenCapture", disk = "AllFiles"
    case files = "FilesAndFolders", automation = "Automation", microphone = "Microphone"
}

package struct PermissionStatus: Equatable, Sendable {
    package init() {}

    package var control = false
    package var screen = false
    package var disk: Bool? = false
    package enum Microphone { case unrequested, granted, unavailable }
    package var mic: Microphone = .unrequested
    package var folders: [String] = []
    package var apps: [String] = []

    package func granted(_ permission: Permission) -> Bool {
        switch permission {
        case .control: control
        case .screen: screen
        case .disk: disk == true
        case .microphone: mic == .granted
        case .files: disk == true || !folders.isEmpty
        case .automation: !apps.isEmpty
        }
    }

    package func scope(_ permission: Permission) -> String? {
        switch permission {
        case .disk where disk == nil: "Check access in System Settings"
        case .files where disk == true: "Covered by Full Disk Access"
        case .files where !folders.isEmpty: "Verified for " + folders.joined(separator: ", ")
        case .automation where !apps.isEmpty: "Verified for " + apps.joined(separator: ", ")
        default: nil
        }
    }
}
