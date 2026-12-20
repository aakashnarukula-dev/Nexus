import AppKit
import ApplicationServices
import AVFoundation
import NexusCore

/// Only poll while the guide is visible, including in AppKit's nested modal run loop.
@MainActor
final class PermissionMonitor: ObservableObject {
    @Published private(set) var status = PermissionStatus()
    @Published private(set) var checking: String?
    // Remember what to recheck when reopening the guide, never a cached grant.
    private static var monitoredFolders: Set<String> = []
    private var timer: Timer?
    private var inFlight = false
    private let browserIDs: Set<String> = {
        let handlers = NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
        return Set(handlers.compactMap { Bundle(url: $0)?.bundleIdentifier })
    }()

    func start() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .modalPanel)
        refresh()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // A first folder open may prompt. Never probe a folder the user didn't select.
    func checkFolder(_ name: String) {
        guard checking == nil else { return }
        checking = name
        Self.monitoredFolders.insert(name)
        refresh()
    }

    func refresh() {
        guard timer != nil, !inFlight else { return }
        inFlight = true
        let folders = Self.monitoredFolders
        let targets = NSWorkspace.shared.runningApplications.compactMap { app -> (String, String)? in
            guard let id = app.bundleIdentifier,
                  browserIDs.contains(id) || id == "com.apple.finder" || id == "com.apple.systemevents"
            else { return nil }
            return (id, app.localizedName ?? id)
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let next = Self.read(folders: folders, targets: targets)
            RunLoop.main.perform(inModes: [.modalPanel, .default]) {
                MainActor.assumeIsolated {
                    guard let self, self.timer != nil else { return }
                    self.inFlight = false
                    guard folders == Self.monitoredFolders else {
                        self.refresh()
                        return
                    }
                    if self.checking != nil { self.checking = nil }
                    if self.status != next { self.status = next }
                }
            }
        }
    }

    nonisolated private static func read(folders: Set<String>, targets: [(String, String)]) -> PermissionStatus {
        var result = PermissionStatus()
        result.control = AXIsProcessTrusted()
        result.screen = CGPreflightScreenCaptureAccess()
        result.disk = protectedFileAccessible()
        result.mic = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .unrequested
        default: .unavailable
        }
        result.folders = folders.filter(canOpenFolder).sorted()
        let apps = targets.compactMap { id, name -> String? in
            let target = NSAppleEventDescriptor(bundleIdentifier: id)
            let wildcard = AEEventClass(typeWildCard)
            return AEDeterminePermissionToAutomateTarget(target.aeDesc, wildcard, wildcard, false) == noErr ? name : nil
        }
        result.apps = Set(apps).sorted()
        return result
    }

    // macOS has no public Full Disk Access flag. Test protected system metadata
    // without reading its contents. A missing file is not evidence of a grant.
    nonisolated private static func protectedFileAccessible() -> Bool? {
        let fd = open("/Library/Preferences/com.apple.TimeMachine.plist", O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return errno == EPERM ? false : nil }
        close(fd)
        return true
    }

    nonisolated private static func canOpenFolder(_ name: String) -> Bool {
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name).path
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }
}
