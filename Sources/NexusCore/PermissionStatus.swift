package enum Permission: String, CaseIterable {
    case control = "Accessibility", screen = "ScreenCapture", disk = "AllFiles"
    case files = "FilesAndFolders", automation = "Automation", microphone = "Microphone"
}

package struct AutomationTarget: Identifiable, Equatable, Sendable {
    package let id: String
    package let name: String
    package let authorized: Bool

    package init(id: String, name: String, authorized: Bool) {
        self.id = id
        self.name = name
        self.authorized = authorized
    }
}

package enum PermissionRequest: Equatable, Sendable {
    case screen
    case automation(AutomationTarget)

    package var permission: Permission {
        switch self {
        case .screen: .screen
        case .automation: .automation
        }
    }
}

package struct PermissionStatus: Equatable, Sendable {
    package init() {}

    package var control = false
    package var screen = false
    package var disk: Bool? = false
    package enum Microphone { case unrequested, granted, unavailable }
    package var mic: Microphone = .unrequested
    package var folders: [String] = []
    package var targets: [AutomationTarget] = []

    private var apps: [String] { targets.filter(\.authorized).map(\.name) }

    // Another app's approval must never satisfy a request for this target.
    package func allows(_ request: PermissionRequest) -> Bool {
        switch request {
        case .screen: screen
        case .automation(let target): targets.contains { $0.id == target.id && $0.authorized }
        }
    }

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
