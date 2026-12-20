import AppKit
import NexusCore

final class AppDelegate: NSObject, NSApplicationDelegate, WindowControllerDelegate {
    let paths = NexusPaths()
    var settings = Settings()
    private var settingsWindow: SettingsWindow?
    private var controllers: [WindowController] = []
    var windowControllers: [WindowController] { controllers }
    private let shell = PaneEnv.loginShell()
    private var zshDir = ""
    private let launchedAt = ProcessInfo.processInfo.systemUptime
    private let timing = ProcessInfo.processInfo.environment["NEXUS_TIMING"] != nil

    private var startingUp = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        settings = Settings.load(paths)
        updateAssistantMenu()
        if DebugHooks.env["NEXUS_SNAPSHOT"] == nil {
            PermissionsDialog.showIfNeeded()
        }
        startingUp = false
        zshDir = (try? ZshIntegration.write(to: paths.home.appendingPathComponent("zsh")).path) ?? ""
        if let saved = usesRealHome ? SessionState.load(paths) : nil, shouldReopen(saved) {
            saved.windows.forEach(reopen)
            controllers.first { $0.panes.contains(where: \.isPinned) }?.window?.makeKeyAndOrderFront(nil)
        } else {
            newWindow(nil)
        }
        if usesRealHome {
            // Kept current all the time, so a force quit or crash still leaves it behind.
            let timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.saveSession() }
            }
            timer.tolerance = 0.2
            sessionTimer = timer
        }
        NSApp.activate(ignoringOtherApps: true)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(replyWithPaneGeometry(_:)),
            name: Notification.Name("com.aakashnarukula.syncshot.onyx-pane-request"),
            object: nil
        )
        log("first pane")
        DebugHooks.runScriptIfAny(self)
    }

    /// Like Terminal.app: closing the last window leaves Nexus running; the Dock icon reopens one.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        DebugHooks.env["NEXUS_SNAPSHOT"] != nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !startingUp, controllers.isEmpty { newWindow(nil) }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard DebugHooks.env["NEXUS_SNAPSHOT"] != nil || confirmClose(controllers.flatMap(\.panes).map(\.closeRisk), .app) else {
            return .terminateCancel
        }
        // Record what is open before the panes stop, then stop recording.
        saveSession()
        terminating = true
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Signal every pane first, then reap them all against one deadline.
        log("quit: stopping panes")
        let all = controllers.flatMap(\.panes).compactMap { $0.beginShutdown() }
        PaneProcesses.reap(all, within: 3)
        log("quit: \(all.count) panes stopped")
    }

    // MARK: Windows and panes

    // SyncShot captures the native window using Screen Recording and crops it
    // to these bounds. Only window geometry is shared, never terminal content.
    @objc private func replyWithPaneGeometry(_ notification: Notification) {
        guard let request = notification.object as? String, UUID(uuidString: request) != nil,
              let info = notification.userInfo, info["pid"] as? Int32 == getpid(),
              let x = info["x"] as? Double, let y = info["y"] as? Double,
              x.isFinite, y.isFinite else { return }
        let pointer = NSPoint(x: x, y: y)
        var geometry: [String: Any] = [:]
        if let window = NSApp.orderedWindows.first(where: {
            $0.isVisible && !$0.isMiniaturized && $0.isOnActiveSpace && $0.frame.contains(pointer)
        }), let controller = controllers.first(where: { $0.window === window }),
           let pane = controller.panes.first(where: {
               !$0.isHiddenOrHasHiddenAncestor && $0.bounds.contains($0.convert(window.convertPoint(fromScreen: pointer), from: nil))
           }) {
            let frame = window.frame
            let bounds = frame.intersection(window.convertToScreen(pane.convert(pane.bounds, to: nil)))
            if !bounds.isEmpty {
                geometry = [
                    "window": window.windowNumber,
                    "left": (bounds.minX - frame.minX) / frame.width,
                    "top": (frame.maxY - bounds.maxY) / frame.height,
                    "right": (bounds.maxX - frame.minX) / frame.width,
                    "bottom": (frame.maxY - bounds.minY) / frame.height,
                ]
            }
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.aakashnarukula.syncshot.onyx-pane-reply"),
            object: request, userInfo: geometry, deliverImmediately: true
        )
    }

    private var current: WindowController? {
        controllers.first { $0.window?.isMainWindow == true } ?? controllers.last
    }

    /// ⌘N: a new terminal in the current window, or a new window once it holds six.
    @objc func newClaudePane(_ sender: Any?) { addPane(assistant: .claude) }
    @objc func newCodexPane(_ sender: Any?) { addPane(assistant: .codex) }

    @objc func chooseAssistant(_ sender: NSMenuItem) {
        guard Assistant.allCases.indices.contains(sender.tag) else { return }
        setAssistant(Assistant.allCases[sender.tag], ask: settings.askForAssistant)
    }

    @objc func toggleAssistantPicker(_ sender: Any?) {
        setAssistant(settings.assistant, ask: !settings.askForAssistant)
    }

    private func setAssistant(_ assistant: Assistant, ask: Bool) {
        settings.assistant = assistant
        settings.askForAssistant = ask
        if usesRealHome { try? settings.save(paths) }
        updateAssistantMenu()
    }

    private var choosingAssistant = false

    /// Fresh terminals offer both assistants unless the user explicitly remembers a choice.
    private func assistantForNewTerminal() -> Assistant? {
        guard settings.askForAssistant else { return settings.assistant }
        // Existing scripted terminal tests stay noninteractive and never change preferences.
        if DebugHooks.env["NEXUS_SNAPSHOT"] != nil { return settings.assistant }
        guard !choosingAssistant else { return nil }
        choosingAssistant = true
        defer { choosingAssistant = false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Choose an assistant"
        alert.informativeText = "Open Claude Code or Codex with your ChatGPT account in a new terminal."
        alert.addButton(withTitle: "Claude Code")
        alert.addButton(withTitle: "Codex (ChatGPT)")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Use this assistant automatically next time"
        let assistant: Assistant
        switch alert.runModal() {
        case .alertFirstButtonReturn: assistant = .claude
        case .alertSecondButtonReturn: assistant = .codex
        default: return nil
        }
        setAssistant(assistant, ask: alert.suppressionButton?.state != .on)
        return assistant
    }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            settingsWindow = SettingsWindow { [weak self] assistant, ask in
                self?.setAssistant(assistant, ask: ask)
            }
        }
        settingsWindow?.update(settings)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func updateAssistantMenu() {
        settingsWindow?.update(settings)
        NSApp.mainMenu?.item(withTitle: "Shell")?.submenu?
            .item(withTitle: "Ask When Opening a Terminal")?.state = settings.askForAssistant ? .on : .off
        guard let menu = NSApp.mainMenu?.item(withTitle: "Shell")?.submenu?
            .item(withTitle: "Default Assistant")?.submenu else { return }
        for item in menu.items {
            item.state = Assistant.allCases[item.tag] == settings.assistant ? .on : .off
        }
    }

    @objc func newPane(_ sender: Any?) {
        guard let assistant = assistantForNewTerminal() else { return }
        addPane(assistant: assistant)
    }

    private func addPane(assistant: Assistant?, prefill: String? = nil, command: String? = nil) {
        let t0 = ProcessInfo.processInfo.systemUptime
        if let c = current, c.canAddPane {
            c.addPane(assistant: assistant, prefill: prefill, command: command)
        } else {
            openWindow(assistant: assistant, prefill: prefill, command: command)
        }
        log(String(format: "new pane %.1f ms", (ProcessInfo.processInfo.systemUptime - t0) * 1000))
    }

    @objc func newWindow(_ sender: Any?) {
        guard let assistant = assistantForNewTerminal() else { return }
        openWindow(assistant: assistant)
    }

    @objc func showPermissions(_ sender: Any?) { PermissionsDialog.show() }

    @objc func newShellPane(_ sender: Any?) {
        addPane(assistant: nil)
    }

    @objc func newCodexResumePane(_ sender: Any?) {
        guard let selection = CodexLaunchDialog.choose(parent: current?.window) else { return }
        addPane(assistant: .codex, command: PaneEnv.selectedCodexCommand(model: selection.model, effort: selection.effort, fast: selection.fast, resume: selection.resume))
    }

    private func openWindow(assistant: Assistant?, prefill: String? = nil, command: String? = nil) {
        let showsTabs = current?.showsTabs == true
        let frame: NSRect
        if let last = current?.window?.frame {
            frame = last.offsetBy(dx: 28, dy: -28)
        } else {
            frame = defaultFrame
        }
        let c = WindowController(owner: self, frame: frame)
        controllers.append(c)
        c.showWindow(nil)
        c.addPane(assistant: assistant, prefill: prefill, command: command)
        if showsTabs { c.setTabsVisible(true) }
    }

    private var defaultFrame: NSRect {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: min(1280, screen.width * 0.85), height: min(820, screen.height * 0.85))
        return NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
    }

    // MARK: Reopening what was open

    private var claude: ClaudeSessions { PaneView.claude }
    private var sessionTimer: Timer?
    private var lastSavedSession: SessionState?
    private var terminating = false
    /// Test runs (`NEXUS_SNAPSHOT`) leave the real session and settings alone unless given their own NEXUS_HOME.
    private var usesRealHome: Bool {
        DebugHooks.env["NEXUS_SNAPSHOT"] == nil || DebugHooks.env["NEXUS_HOME"] != nil
    }

    /// A pin opts in to automatic restore. Other workspaces can reopen through the launch prompt.
    private func shouldReopen(_ saved: SessionState) -> Bool {
        if saved.windows.contains(where: { $0.panes.prefix(GridLayout.maxPanes).contains(where: \.isPinned) }) {
            return true
        }
        let n = saved.conversations(where: claude.hasTranscript).count
            + saved.windows.flatMap(\.panes).filter { $0.assistant == .codex }.count
        guard n > 0 else { return false }
        if DebugHooks.env["NEXUS_SNAPSHOT"] != nil { return true }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Reopen your last terminals?"
        alert.informativeText = "\(n) saved assistant terminals from last time. Each resumes its saved conversation. Older Codex terminals without a saved conversation ID open the conversation picker."
            + " Start Fresh opens one new terminal. You can still use claude --resume or codex resume later."
        alert.addButton(withTitle: "Reopen")
        alert.addButton(withTitle: "Start Fresh")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Opens a saved window: same place (if still on a screen), same terminals in the same order.
    private func reopen(_ saved: SessionState.Window) {
        var frame = defaultFrame
        if saved.frame.count == 4 {
            let f = NSRect(x: saved.frame[0], y: saved.frame[1], width: saved.frame[2], height: saved.frame[3])
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(f) }) { frame = f }
        }
        let c = WindowController(owner: self, frame: frame)
        controllers.append(c)
        c.showWindow(nil)
        let panes = saved.panes.isEmpty ? [nil] : saved.panes.prefix(GridLayout.maxPanes).map { Optional($0) }
        panes.forEach { c.addPane(restoring: $0, assistant: settings.assistant, at: c.panes.count) }
        c.grid.restoreColumns(saved.columns)
        if let selected = c.panes.firstIndex(where: \.isPinned) ?? saved.selectedTab {
            c.setTabsVisible(true, selecting: selected)
        }
    }

    func saveSession() {
        guard usesRealHome, !startingUp, !terminating else { return }
        let windows = controllers.compactMap { c -> SessionState.Window? in
            guard let f = c.window?.frame, !c.panes.isEmpty else { return nil }
            return .init(frame: [f.minX, f.minY, f.width, f.height], panes: c.panes.map { $0.sessionPane(claude) },
                         columns: c.grid.columnCounts,
                         selectedTab: c.showsTabs ? c.focused.flatMap { c.panes.firstIndex(of: $0) } ?? 0 : nil)
        }
        let session = SessionState(windows: windows)
        guard session != lastSavedSession else { return }
        if (try? session.save(paths)) != nil {
            lastSavedSession = session
        }
    }

    func makePane(for controller: WindowController, restoring: SessionState.Pane?, assistant: Assistant?, prefill: String?, command override: String?) -> PaneView {
        var cwd = FileManager.default.fileExists(atPath: developerDir) ? developerDir : NSHomeDirectory()
        // nil explicitly means a plain shell, including when restoring a saved pane.
        let selected: Assistant? = restoring != nil ? restoring?.assistant : assistant
        var command = override ?? selected?.command ?? ""
        var resuming: SessionState.Pane?
        if let restoring {
            var isDir: ObjCBool = false
            let folderThere = FileManager.default.fileExists(atPath: restoring.cwd, isDirectory: &isDir) && isDir.boolValue
            if folderThere { cwd = restoring.cwd }
            if selected == .codex {
                command = PaneEnv.codexCommand(resuming: true, sessionID: restoring.codexSession)
                resuming = restoring
            }
            // Back into the same conversation. Claude finds it by folder, so only in its own folder;
            // one that never got a message starts fresh.
            if selected == .claude, folderThere, let id = restoring.claudeSession, claude.hasTranscript(id: id) {
                command = ClaudeSessions.resumeCommand(id: id)
                resuming = restoring
            }
        }
        let pane = PaneView(cwd: cwd, fontSize: CGFloat(settings.fontSize), scrollbackLines: settings.scrollbackLimit)
        pane.assistant = selected
        pane.resuming = resuming
        pane.isPinned = restoring?.isPinned ?? false
        let base = ProcessInfo.processInfo.environment
        let launch = PaneEnv.launch(shell: shell, firstCommand: prefill ?? DebugHooks.paneCommand ?? command,
                                    zdotdir: zshDir, userZdotdir: base["ZDOTDIR"], submitFirstCommand: prefill == nil)
        pane.start(shell: shell, args: launch.args, execName: launch.execName,
                   env: PaneEnv.build(base: base, assistant: selected).merging(launch.env) { _, new in new })
        if let input = launch.initialInput { pane.terminal.send(txt: input) }
        return pane
    }

    func windowControllerDidClose(_ controller: WindowController) {
        controllers.removeAll { $0 === controller }
        if !transferringTab { saveSession() }
    }

    /// Respect stacking order: a full window or the source blocks windows underneath it.
    private func dropWindow(at point: NSPoint) -> WindowController? {
        for window in NSApp.orderedWindows where window.isVisible && !window.isMiniaturized
            && window.alphaValue > 0 && window.isOnActiveSpace && window.frame.contains(point) {
            if let controller = controllers.first(where: { $0.window === window }) { return controller }
        }
        return nil
    }

    private func paneDropTarget(from source: WindowController, at point: NSPoint) -> WindowController? {
        guard let target = dropWindow(at: point), target !== source, target.canAddPane else { return nil }
        return target
    }

    private weak var tabDropPreview: WindowController?
    private var transferringTab = false

    private func tabDropTarget(for pane: PaneView, from source: WindowController,
                               at point: NSPoint, grab: CGPoint) -> (window: WindowController, index: Int)? {
        guard let target = dropWindow(at: point), target !== source,
              let index = target.incomingTabSlot(for: pane, at: point, grab: grab) else { return nil }
        return (target, index)
    }

    func updateTabDrop(_ pane: PaneView, from source: WindowController, at point: NSPoint, grab: CGPoint) -> Bool {
        let target = tabDropTarget(for: pane, from: source, at: point, grab: grab)
        if tabDropPreview !== target?.window {
            clearTabDrop()
            tabDropPreview = target?.window
        }
        if let target { target.window.previewIncomingTab(pane, at: target.index) }
        return target != nil
    }

    func clearTabDrop() {
        tabDropPreview?.clearIncomingTab()
        tabDropPreview = nil
    }

    func finishTabDrop(_ pane: PaneView, from source: WindowController, at point: NSPoint, grab: CGPoint, frame: NSRect) {
        let target = tabDropTarget(for: pane, from: source, at: point, grab: grab)
        source.cancelTabDrag()
        guard let target else {
            tearOffPane(pane, from: source, at: point, frame: frame)
            return
        }
        transferringTab = true
        defer {
            transferringTab = false
            saveSession()
        }
        source.detach(pane)
        target.window.adopt(pane, at: target.index)
        target.window.window?.makeKeyAndOrderFront(nil)
    }

    func updatePaneDrag(from source: WindowController, at point: NSPoint) -> Bool {
        let target = paneDropTarget(from: source, at: point)
        for controller in controllers where controller !== target { controller.grid.clearInsertion() }
        guard let target, let window = target.window else { return false }
        let local = target.grid.convert(window.convertPoint(fromScreen: point), from: nil)
        _ = target.grid.showInsertion(at: local)
        return true
    }

    func finishPaneDrag() { controllers.forEach { $0.grid.clearInsertion() } }

    func paneDropFrame(for pane: PaneView, from source: WindowController, at point: NSPoint) -> NSRect? {
        if let target = paneDropTarget(from: source, at: point), let window = target.window {
            let local = target.grid.convert(window.convertPoint(fromScreen: point), from: nil)
            let frame = target.grid.showInsertion(at: local)
            return window.convertToScreen(target.grid.convert(frame, to: nil))
        }
        var frame = detachedWindowFrame(for: pane, from: source, at: point).insetBy(dx: Theme.margin, dy: Theme.margin)
        frame.size.height -= Theme.topBarHeight
        return frame
    }

    private func detachedWindowFrame(for pane: PaneView, from source: WindowController, at point: NSPoint) -> NSRect {
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let contentSize = source.showsTabs ? defaultFrame.size : CGSize(
            width: max(pane.frame.width + Theme.margin * 2, 640),
            height: max(pane.frame.height + Theme.topBarHeight + Theme.margin * 2, 400))
        let size = source.panes.count == 1 && source.window?.styleMask.contains(.fullScreen) != true
            ? source.window?.frame.size ?? contentSize
            : NSWindow.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize), styleMask: style).size
        var frame = NSRect(x: point.x - size.width / 2, y: point.y - size.height + Theme.topBarHeight / 2,
                           width: size.width, height: size.height)
        if let screen = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame {
            frame.size.width = min(frame.width, screen.width)
            frame.size.height = min(frame.height, screen.height)
            frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - frame.height)
        }
        return frame
    }

    /// Move the live view, not its process. A one-pane source closes without stopping its pane.
    func movePane(_ pane: PaneView, from source: WindowController, toScreenPoint point: NSPoint) {
        guard source.panes.contains(pane) else { return }
        let target = paneDropTarget(from: source, at: point)
        if let target {
            if let window = target.window {
                _ = target.grid.showInsertion(at: target.grid.convert(window.convertPoint(fromScreen: point), from: nil))
            }
            let index = target.grid.insertionIndex
            source.detach(pane)
            target.grid.clearInsertion(restoring: false)
            target.adopt(pane, at: index)
            finishPaneDrag()
            target.window?.makeKeyAndOrderFront(nil)
            saveSession()
            return
        }
        tearOffPane(pane, from: source, at: point)
    }

    private func tearOffPane(_ pane: PaneView, from source: WindowController, at point: NSPoint, frame: NSRect? = nil) {
        guard source.panes.contains(pane) else { return }
        finishPaneDrag()
        let frame = frame ?? detachedWindowFrame(for: pane, from: source, at: point)
        // Pulling the only pane moves its existing window instead of destroying and recreating it.
        if source.panes.count == 1, source.window?.styleMask.contains(.fullScreen) != true {
            source.window?.setFrame(frame, display: true)
            source.window?.makeKeyAndOrderFront(nil)
            pane.focus()
            saveSession()
            return
        }
        let fullScreen = source.window?.styleMask.contains(.fullScreen) == true
        let showsTabs = source.showsTabs
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let c = WindowController(owner: self, frame: NSWindow.contentRect(forFrameRect: frame, styleMask: style))
        if fullScreen {
            c.window?.collectionBehavior.insert(.fullScreenAuxiliary)
        }
        controllers.append(c)
        c.showWindow(nil)
        source.detach(pane)
        c.adopt(pane)
        if showsTabs { c.setTabsVisible(true) }
        saveSession()
    }

    private var developerDir: String { NSHomeDirectory() + "/Developer" }

    // MARK: Menu actions

    @objc func closePane(_ sender: Any?) {
        if let settingsWindow, settingsWindow.isKeyWindow {
            settingsWindow.performClose(sender)
            return
        }
        current?.closePane(sender)
    }

    @objc func clearPane(_ sender: Any?) { current?.clearPane(sender) }

    @objc func toggleLayout(_ sender: Any?) { current?.toggleLayout() }

    @objc func focusPane(_ sender: NSMenuItem) { current?.focusPane(at: sender.tag) }

    @objc func moveFocus(_ sender: NSMenuItem) {
        let dirs: [(CGFloat, CGFloat)] = [(-1, 0), (1, 0), (0, 1), (0, -1)]
        let d = dirs[sender.tag]
        current?.moveFocus(dx: d.0, dy: d.1)
    }

    @objc func biggerFont(_ sender: Any?) { setFont(settings.fontSize + 1) }
    @objc func smallerFont(_ sender: Any?) { setFont(settings.fontSize - 1) }
    @objc func defaultFont(_ sender: Any?) { setFont(Settings().fontSize) }

    private func setFont(_ size: Double) {
        settings.fontSize = min(max(size, 9), 28)
        if usesRealHome { try? settings.save(paths) }  // test runs don't touch the real settings
        controllers.forEach { $0.setFontSize(CGFloat(settings.fontSize)) }
    }

    func log(_ what: String) {
        guard timing else { return }
        FileHandle.standardError.write(Data(String(format: "[nexus] %@ (+%.0f ms since launch)\n", what,
                                                   (ProcessInfo.processInfo.systemUptime - launchedAt) * 1000).utf8))
    }
}
