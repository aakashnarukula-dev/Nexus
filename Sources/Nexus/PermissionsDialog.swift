import AppKit
import AVFoundation
import SwiftUI
import NexusCore

/// Keep the source visible while System Settings is frontmost. Only the user
/// can approve a permission, so opening a pane never counts as a grant.
@MainActor
final class PermissionsDialog: NSObject, NSWindowDelegate {
    private static let shownKey = "privacyGuideShown"
    private static var current: PermissionsDialog?

    static func showIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: shownKey) else { return }
        show()
        UserDefaults.standard.set(true, forKey: shownKey)
    }

    static func show() {
        if let current {
            current.panel.makeKeyAndOrderFront(nil)
            return
        }
        let dialog = PermissionsDialog()
        current = dialog
        defer { current = nil }
        dialog.run()
    }

    private var quitRequested = false
    private let panel = NSPanel(contentRect: .zero,
                                styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                                backing: .buffered, defer: false)

    private func run() {
        let parent = NSApp.mainWindow
        panel.delegate = self
        panel.title = "Nexus permissions"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        // Take keyboard focus on click without activating the terminal behind Settings.
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = Theme.hex(0x141414)
        let monitor = PermissionMonitor()
        let host = NSHostingView(rootView: PermissionGuide(
            monitor: monitor,
            finish: { NSApp.stopModal() }
        ))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        if let parent {
            let rect = NSRect(x: parent.frame.midX - panel.frame.width / 2,
                              y: parent.frame.midY - panel.frame.height / 2,
                              width: panel.frame.width, height: panel.frame.height)
            panel.setFrame(panel.constrainFrameRect(rect, to: parent.screen), display: false)
        } else {
            panel.center()
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        monitor.start()
        // The modal loop disables the regular Close Terminal and Quit menu items.
        // Handle only this panel's shortcuts, then unwind before asking Nexus to quit.
        let shortcuts = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, NSApp.modalWindow === panel, panel.isKeyWindow,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
            else { return event }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "w": break
            case "q": quitRequested = true
            default: return event
            }
            NSApp.stopModal()
            return nil
        }
        NSApp.runModal(for: panel)
        if let shortcuts { NSEvent.removeMonitor(shortcuts) }
        monitor.stop()
        panel.orderOut(nil)
        if quitRequested { NSApp.terminate(nil) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.stopModal()
        return false
    }
}

/// Send the running .app as a Finder file URL, never just its icon bitmap.
private struct AppDragIcon: NSViewRepresentable {
    final class Source: NSImageView, NSDraggingSource {
        private var dragStarted = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        // Keep System Settings in front while dragging from an inactive Nexus.
        override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) { dragStarted = false }
        override func mouseDragged(with event: NSEvent) {
            guard !dragStarted, let image else { return }
            dragStarted = true
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: image)
            NSApp.preventWindowOrdering()
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }
    }

    func makeNSView(context: Context) -> Source {
        let view = Source()
        view.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityLabel("Drag Nexus into System Settings")
        view.toolTip = Bundle.main.bundlePath
        return view
    }

    func updateNSView(_ nsView: Source, context: Context) {}
}

private struct PermissionGuide: View {
    @ObservedObject var monitor: PermissionMonitor
    let finish: () -> Void
    @State private var requestingMic = false
    @State private var failedToOpen = false

    private var controlName: String {
        if #available(macOS 27, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nexus permissions").font(.system(size: 21, weight: .semibold))
                Text("Choose what tools running in Nexus can access. All permissions are optional.")
                    .foregroundStyle(.secondary).font(.callout)
            }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    AppDragIcon().frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Drag Nexus into Settings").font(.headline)
                        Text("If Nexus is missing from \(controlName) or Full Disk Access, drag this icon into the list or use +.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).background(Color(nsColor: Theme.accent).opacity(0.09))
                row("cursorarrow.click.2", controlName, "Read and control other apps, including browsers.", .control)
                Divider()
                row("rectangle.dashed.badge.record", "Screen & System Audio Recording",
                    "Capture visible windows, browser tabs and Mac audio.", .screen)
                Divider()
                row("internaldrive", "Full Disk Access", "Read protected data, including mail and messages.", .disk)
            }
            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 6) {
                Text("Other permissions").font(.headline)
                VStack(spacing: 0) {
                    row("folder", "Files & Folders", "Choose a folder to check. macOS may ask for access.", .files)
                    Divider()
                    row("globe", "Automation", "Choose a running browser or app to control.", .automation)
                    Divider()
                    row("mic", "Microphone", "Use voice input in terminal tools.", .microphone)
                }
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            }
            if failedToOpen {
                Text("Open System Settings → Privacy & Security to review access.").foregroundStyle(.orange)
            }
            HStack {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                .buttonStyle(.link)
                Spacer()
                Button("Done", action: finish).keyboardShortcut(.defaultAction).frame(minWidth: 72)
            }
        }
        .padding(.horizontal, 20).padding(.top, 32).padding(.bottom, 18)
        .frame(width: 500)
        .preferredColorScheme(.dark)
        .onExitCommand(perform: finish)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            monitor.refresh()
        }
    }

    private func row(_ symbol: String, _ name: String, _ detail: String, _ permission: Permission) -> some View {
        let scope = monitor.status.scope(permission)
        return HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(Color(nsColor: Theme.accent))
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium))
                if let review = monitor.needsReview[permission] {
                    Button(reviewLabel(review)) { openSettings(permission) }
                        .buttonStyle(.link).font(.system(size: 11.5))
                } else {
                    Text(scope ?? detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .lineLimit(2).help(scope ?? detail)
                }
            }
            Spacer(minLength: 2)
            if monitor.status.granted(permission) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16)).foregroundStyle(Color(nsColor: Theme.dotWorking))
                    .accessibilityLabel("\(name), granted")
                    .help(scope ?? "Access granted")
            }
            if permission == .files && monitor.status.disk != true {
                Menu("Check") {
                    ForEach(["Desktop", "Documents", "Downloads"], id: \.self) { folder in
                        Button(folder) { monitor.checkFolder(folder) }
                    }
                }
                .fixedSize().disabled(monitor.checking != nil)
                .accessibilityLabel("Check folder access")
            }
            action(for: permission, name: name)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func reviewLabel(_ request: PermissionRequest) -> String {
        switch request {
        case .screen: "Review screen access in Settings"
        case .automation(let target): "Review \(target.name) in Settings"
        }
    }

    private func openSettings(_ permission: Permission) {
        if permission == .control {
            monitor.requestControl()
        }
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(permission.rawValue)")!
        failedToOpen = !NSWorkspace.shared.open(url)
    }

    @ViewBuilder private func action(for permission: Permission, name: String) -> some View {
        let busy = requestingMic || monitor.requesting != nil
        switch permission {
        case .screen where !monitor.status.screen:
            Button("Request") {
                monitor.request(.screen)
            }
            .disabled(busy)
            .accessibilityLabel("Request screen and system audio recording access")
        case .automation:
            Menu("Request") {
                if monitor.status.targets.isEmpty {
                    Text("Open a browser or Finder first")
                }
                ForEach(monitor.status.targets) { target in
                    Button {
                        monitor.request(.automation(target))
                    } label: {
                        if target.authorized {
                            Label(target.name, systemImage: "checkmark")
                        } else {
                            Text(target.name)
                        }
                    }
                    .disabled(target.authorized)
                }
                Divider()
                Button("Automation Settings…") { openSettings(.automation) }
            }
            .fixedSize().disabled(busy)
            .accessibilityLabel("Request automation access")
        case .microphone where monitor.status.mic == .unrequested:
            Button("Request") {
                requestingMic = true
                Task { @MainActor in
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    monitor.refresh()
                    requestingMic = false
                }
            }
            .disabled(busy)
            .accessibilityLabel("Request microphone access")
        default:
            Button(permission == .screen ? "Manage" : "Open") { openSettings(permission) }
                .accessibilityLabel("Open \(name)")
        }
    }
}
