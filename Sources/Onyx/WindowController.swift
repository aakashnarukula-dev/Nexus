import AppKit
import OnyxCore

/// Window that reports which pane's terminal got keyboard focus.
final class OnyxWindow: NSWindow {
    var onFirstResponder: ((NSResponder?) -> Void)?

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let ok = super.makeFirstResponder(responder)
        if ok { onFirstResponder?(responder) }
        return ok
    }
}

/// Top strip: traffic lights, terminal controls, and tabs when enabled.
final class TopBar: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override var isFlipped: Bool { true }

    /// Double-click follows System Settings › Desktop & Dock › "Double-click a window's title bar".
    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 2 else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize" {
        case "Minimize": window?.performMiniaturize(nil)
        case "None": break
        default: window?.performZoom(nil)
        }
    }
}

@MainActor protocol WindowControllerDelegate: AnyObject {
    func makePane(for controller: WindowController, restoring: SessionState.Pane?, assistant: Assistant?) -> PaneView
    func windowControllerDidClose(_ controller: WindowController)
    func saveSession()
    func movePane(_ pane: PaneView, from source: WindowController, toScreenPoint point: NSPoint)
    func tearOffPane(_ pane: PaneView, from source: WindowController, at point: NSPoint)
    func updatePaneDrag(from source: WindowController, at point: NSPoint) -> Bool
    func finishPaneDrag()
    func paneDropFrame(for pane: PaneView, from source: WindowController, at point: NSPoint) -> NSRect?
}

/// One Onyx window holding up to `GridLayout.maxPanes` independent terminals.
final class WindowController: NSWindowController, NSWindowDelegate, PaneViewDelegate {
    weak var host: WindowControllerDelegate?
    let topBar = TopBar()
    let grid = GridView()
    private let addButton = HoverButton(title: "+")
    private let countLabel = NSTextField(labelWithString: "")
    private let layoutButton = TitleBarButton()
    private let tabBaseline = CALayer()
    private var tabs: [TerminalTab] = []
    private var tabFrames: [CGRect] = []
    private struct TabDrag {
        let tab: TerminalTab
        let grab: CGPoint
        let source: Int
        var destination: Int
        var preview: TerminalDragPreview?
    }
    private var tabDrag: TabDrag?
    private var tabEscapeMonitor: Any?
    private(set) var panes: [PaneView] = []
    private(set) weak var focused: PaneView?
    private(set) var showsTabs = false
    var canAddPane: Bool { panes.count < GridLayout.maxPanes }

    init(owner: WindowControllerDelegate, frame: NSRect) {
        self.host = owner
        let window = OnyxWindow(contentRect: frame,
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: false)
        window.title = "Onyx"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Theme.background
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = CGSize(width: 640, height: 400)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.delegate = self
        window.onFirstResponder = { [weak self] r in self?.responderChanged(r) }

        let content = NSView()
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.background.cgColor
        window.contentView = content
        content.addSubview(grid)
        grid.onReorder = { [weak self] order in self?.panes = order }
        grid.onTearOff = { [weak self] pane, point in
            guard let self else { return }
            self.host?.movePane(pane, from: self, toScreenPoint: point)
        }
        grid.onDragLocation = { [weak self] point in
            guard let self else { return false }
            return self.host?.updatePaneDrag(from: self, at: point) ?? false
        }
        grid.onDragFinished = { [weak self] in self?.host?.finishPaneDrag() }
        grid.onDropFrame = { [weak self] pane, point in
            guard let self else { return nil }
            return self.host?.paneDropFrame(for: pane, from: self, at: point)
        }
        content.addSubview(topBar)
        topBar.wantsLayer = true
        tabBaseline.backgroundColor = Theme.borderIdle.cgColor
        topBar.layer?.addSublayer(tabBaseline)
        tabBaseline.isHidden = true
        addButton.fontSize = 17
        addButton.toolTip = "New terminal (⌘N)"
        addButton.target = self
        addButton.action = #selector(addTapped)
        topBar.addSubview(addButton)
        countLabel.font = Theme.ui(11, .medium)
        countLabel.textColor = Theme.muted
        topBar.addSubview(countLabel)

        layoutButton.isBordered = false
        layoutButton.imagePosition = .imageOnly
        layoutButton.target = self
        layoutButton.action = #selector(toggleLayout)
        topBar.addSubview(layoutButton)
        updateLayoutButton()

        NotificationCenter.default.addObserver(self, selector: #selector(layoutAll),
                                               name: NSView.frameDidChangeNotification, object: content)
        content.postsFrameChangedNotifications = true
        layoutAll()
        // Keep pane headers in step with the shell's folder / the running program, like Terminal.
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.panes.forEach { $0.refreshTitle() }
                self?.updateTabTitles()
            }
        }
        timer.tolerance = 0.1
        titleTimer = timer
    }

    private var titleTimer: Timer?

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func layoutAll() {
        guard let content = window?.contentView else { return }
        cancelTabDrag()
        let b = content.bounds
        topBar.frame = CGRect(x: 0, y: b.height - Theme.topBarHeight, width: b.width, height: Theme.topBarHeight)
        grid.frame = CGRect(x: 0, y: 0, width: b.width, height: b.height - Theme.topBarHeight)
        layoutTopBar()
    }

    private func layoutTopBar() {
        let h = Theme.topBarHeight
        layoutButton.frame = CGRect(x: topBar.bounds.width - 40, y: (h - 24) / 2, width: 28, height: 24)
        tabBaseline.frame = CGRect(x: 0, y: h - 1, width: topBar.bounds.width, height: 1)
        var x: CGFloat = 78
        let available = layoutButton.frame.minX - x - 34
        let width = max(0, min(204, floor(available / CGFloat(max(tabs.count, 1))) - 3))
        tabFrames = tabs.map { _ in
            let frame = CGRect(x: x, y: 4, width: width, height: h - 4)
            x += width + 3
            return frame
        }
        positionTabs(tabs)
        addButton.frame = CGRect(x: x, y: (h - 22) / 2, width: 24, height: 22)
        countLabel.sizeToFit()
        countLabel.frame.origin = CGPoint(x: addButton.frame.maxX + 6, y: (h - countLabel.frame.height) / 2)
    }

    private func updateLayoutButton() {
        let label = showsTabs ? "Switch to pane view" : "Switch to tab view"
        let symbol = showsTabs ? "rectangle.split.2x1" : "rectangle.topthird.inset.filled"
        layoutButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        layoutButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        layoutButton.contentTintColor = Theme.headerTextFocused
        layoutButton.toolTip = label
        layoutButton.setAccessibilityLabel(label)
    }

    @objc func toggleLayout() {
        setTabsVisible(!showsTabs)
    }

    func setTabsVisible(_ visible: Bool, selecting index: Int? = nil) {
        let savedPane = index.flatMap { panes.indices.contains($0) ? panes[$0] : nil }
        guard let pane = savedPane ?? focused ?? panes.first else { return }
        showsTabs = visible
        tabBaseline.isHidden = !visible
        countLabel.isHidden = visible
        updateLayoutButton()
        if visible {
            let ordered = panes.filter(\.isPinned) + panes.filter { !$0.isPinned }
            if ordered != panes {
                panes = ordered
                grid.setPanes(panes, columns: grid.columnCounts)
            }
        }
        rebuildTabs()
        activate(pane)
    }

    private func rebuildTabs() {
        cancelTabDrag()
        tabs.forEach { $0.removeFromSuperview() }
        tabs = showsTabs ? panes.map { pane in
            let tab = TerminalTab(pane: pane)
            tab.onSelect = { [weak self] in self?.activate($0) }
            tab.onClose = { [weak self] in self?.userClose($0) }
            tab.onTogglePin = { [weak self] in self?.togglePin($0) }
            tab.onDrag = { [weak self] tab, phase, event in self?.handleTabDrag(tab, phase, event) }
            topBar.addSubview(tab)
            return tab
        } : []
        updateTabTitles()
        layoutTopBar()
    }

    private func togglePin(_ pane: PaneView) {
        guard let from = panes.firstIndex(of: pane) else { return }
        pane.isPinned.toggle()
        let destination = pane.isPinned ? 0 : panes.filter(\.isPinned).count
        moveTab(from: from, to: destination)
        host?.saveSession()
    }

    private func moveTab(from: Int, to: Int) {
        panes = GridLayout.moving(panes, from: from, to: to)
        grid.setPanes(panes, columns: grid.columnCounts)
        rebuildTabs()
    }

    private func handleTabDrag(_ tab: TerminalTab, _ phase: TerminalTab.DragPhase, _ event: NSEvent) {
        guard let window else { return }
        if phase == .began {
            guard let index = tabs.firstIndex(of: tab) else { return }
            cancelTabDrag()
            let press = topBar.convert(event.locationInWindow, from: nil)
            let visible = tab.presentedFrame
            tab.place(in: visible.contains(press) ? visible : tab.frame, animated: false)
            let frame = tab.convert(tab.bounds, to: nil)
            let grab = CGPoint(x: event.locationInWindow.x - frame.minX, y: event.locationInWindow.y - frame.minY)
            tabDrag = TabDrag(tab: tab, grab: grab, source: index, destination: index)
            tab.layer?.zPosition = 1
            NSCursor.closedHand.push()
            tabEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return event }
                self?.cancelTabDrag(animated: true)
                return nil
            }
            return
        }
        guard let drag = tabDrag, drag.tab === tab else { return }
        let point = topBar.convert(event.locationInWindow, from: nil)
        let screenPoint = window.convertPoint(toScreen: event.locationInWindow)
        // Pulling below the strip also lets a tab detach from a maximized window.
        let tearsOff = point.y > topBar.bounds.maxY + 20 || !window.frame.contains(screenPoint)
        if tearsOff {
            if phase == .ended {
                cancelTabDrag()
                host?.tearOffPane(tab.pane, from: self, at: screenPoint)
                return
            }
            if drag.preview == nil {
                let frame = window.convertToScreen(tab.convert(tab.bounds, to: nil))
                tabDrag?.preview = TerminalDragPreview(tab: tab, screenFrame: frame)
                tab.place(in: tabFrames[drag.source], animated: false)
                tab.alphaValue = 0.55
                previewTabDestination(drag.source, drag: drag)
            }
            tabDrag?.preview?.follow(screenPoint, grab: drag.grab, joining: false)
            return
        }

        let placement = tabPlacement(at: point, drag: drag)
        if phase == .ended {
            if placement.destination != drag.source {
                tabs = GridLayout.moving(tabs, from: drag.source, to: placement.destination)
                panes = tabs.map(\.pane)
                grid.setPanes(panes, columns: grid.columnCounts)
            }
            cancelTabDrag(animated: true)
            return
        }
        drag.preview?.close()
        tabDrag?.preview = nil
        tab.alphaValue = 1
        tab.place(in: placement.frame, animated: false)
        previewTabDestination(placement.destination, drag: drag)
    }

    private func tabPlacement(at point: CGPoint, drag: TabDrag) -> (frame: CGRect, destination: Int) {
        let boundary = panes.prefix(while: \.isPinned).count
        let range = drag.tab.pane.isPinned ? 0...(boundary - 1) : boundary...(tabs.count - 1)
        let x = min(max(point.x - drag.grab.x, tabFrames[range.lowerBound].minX), tabFrames[range.upperBound].minX)
        var frame = tabFrames[drag.source]
        frame.origin.x = x

        guard topBar.bounds.contains(point), point.x >= tabFrames[0].minX,
              point.x < layoutButton.frame.minX else { return (frame, drag.source) }
        let closest = range.min { abs(tabFrames[$0].minX - x) < abs(tabFrames[$1].minX - x) }
        return (frame, closest ?? drag.source)
    }

    private func previewTabDestination(_ destination: Int, drag: TabDrag) {
        guard destination != drag.destination else { return }
        tabDrag?.destination = destination
        let order = GridLayout.moving(tabs, from: drag.source, to: destination)
        positionTabs(order, animated: true, excluding: drag.tab)
    }

    private func positionTabs(_ order: [TerminalTab], animated: Bool = false, excluding draggedTab: TerminalTab? = nil) {
        let slide = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (tab, frame) in zip(order, tabFrames) where tab !== draggedTab {
            tab.place(in: frame, animated: slide)
        }
    }

    private func tabInsertionIndex(_ index: Int, pinned: Bool) -> Int {
        let boundary = panes.prefix(while: \.isPinned).count
        return pinned ? min(index, boundary) : max(index, boundary)
    }

    private func cancelTabDrag(animated: Bool = false) {
        guard let drag = tabDrag else { return }
        drag.preview?.close()
        drag.tab.alphaValue = 1
        drag.tab.layer?.zPosition = 0
        tabDrag = nil
        if let tabEscapeMonitor { NSEvent.removeMonitor(tabEscapeMonitor) }
        tabEscapeMonitor = nil
        NSCursor.pop()
        positionTabs(tabs, animated: animated)
    }

    private func updateTabTitles() {
        for tab in tabs { tab.update(selected: tab.pane === focused) }
    }

    private func activate(_ pane: PaneView) {
        grid.showTab(showsTabs ? pane : nil)
        pane.focus()
    }

    @objc private func addTapped() {
        (NSApp.delegate as? AppDelegate)?.newPane(nil)
    }

    // MARK: Panes

    /// Adds a terminal in the next default slot. Restoration supplies its saved order.
    func addPane(restoring: SessionState.Pane? = nil, assistant: Assistant?, at index: Int? = nil) {
        guard canAddPane, let host else { return }
        let pane = host.makePane(for: self, restoring: restoring, assistant: assistant)
        pane.delegate = self
        let insertion = GridLayout.addingPane(to: grid.columnCounts)
        panes.insert(pane, at: index ?? (showsTabs ? panes.count : insertion.index))
        grid.setPanes(panes, columns: insertion.columns)
        updateCount()
        activate(pane)
    }

    func close(_ pane: PaneView) {
        guard let i = panes.firstIndex(of: pane) else { return }
        pane.shutdown()
        panes.remove(at: i)
        if panes.isEmpty {
            window?.close()
            return
        }
        grid.setPanes(panes)
        updateCount()
        if focused === pane || focused == nil { activate(panes[min(i, panes.count - 1)]) }
    }

    /// Takes a pane out without stopping it: it is moving to another window.
    func detach(_ pane: PaneView) {
        guard let i = panes.firstIndex(of: pane) else { return }
        panes.remove(at: i)
        if focused === pane { focused = nil }
        pane.isFocused = false
        grid.setPanes(panes, animated: true)
        updateCount()
        if panes.isEmpty {
            window?.close()
        } else {
            let neighbor = panes[min(i, panes.count - 1)]
            activate(showsTabs ? focused ?? neighbor : neighbor)
        }
    }

    /// Takes in a running pane from another window.
    func adopt(_ pane: PaneView, at index: Int? = nil) {
        guard canAddPane else { return }
        pane.delegate = self
        let slot = min(max(index ?? panes.count, 0), panes.count)
        panes.insert(pane, at: showsTabs ? tabInsertionIndex(slot, pinned: pane.isPinned) : slot)
        grid.setPanes(panes, animated: true)
        updateCount()
        grid.layoutSubtreeIfNeeded()
        activate(pane)
    }

    func focusPane(at index: Int) {
        guard panes.indices.contains(index) else { return }
        activate(panes[index])
    }

    func moveFocus(dx: CGFloat, dy: CGFloat) {
        guard let from = focused ?? panes.first else { return }
        if showsTabs {
            guard dx != 0, let index = panes.firstIndex(of: from) else { return }
            focusPane(at: index + (dx < 0 ? -1 : 1))
            return
        }
        guard let to = grid.neighbour(of: from, dx: dx, dy: dy) else { return }
        to.focus()
    }

    func setFontSize(_ size: CGFloat) { panes.forEach { $0.setFontSize(size) } }

    private func updateCount() {
        countLabel.stringValue = panes.count > 1 ? "\(panes.count)/\(GridLayout.maxPanes)" : ""
        rebuildTabs()
    }

    private func responderChanged(_ r: NSResponder?) {
        guard let view = r as? NSView else { return }
        let pane = panes.first { view.isDescendant(of: $0) }
        guard let pane, pane !== focused else { return }
        focused?.isFocused = false
        focused = pane
        pane.isFocused = true
        updateTabTitles()
    }

    // MARK: PaneViewDelegate

    func paneWantsClose(_ pane: PaneView) { userClose(pane) }

    func paneProcessEnded(_ pane: PaneView) { close(pane) }

    func paneActivityChanged(_ pane: PaneView) {
        tabs.first(where: { $0.pane === pane })?.updateActivity()
    }

    /// Close requested by the user: ask first if Claude (or anything) is still running there.
    func userClose(_ pane: PaneView) {
        let risk = pane.closeRisk
        guard risk != .none else { close(pane); return }
        // Say which one: its number and title, and outline it in red while asking.
        let name = closeName(for: pane)
        pane.markedForClosing = true
        defer { pane.markedForClosing = false }
        if !confirmClose([risk], .pane, name: name) { return }
        close(pane)
    }

    /// How the close question names a pane: its number and title.
    func closeName(for pane: PaneView) -> String {
        let number = (panes.firstIndex(of: pane) ?? 0) + 1
        return "terminal \(number), \u{201C}\(PaneTitle.plain(pane.headerTitle))\u{201D}"
    }

    // MARK: Menu actions (first-responder chain)

    @objc func clearPane(_ sender: Any?) { (focused ?? panes.first)?.clear() }

    @objc func closePane(_ sender: Any?) {
        if let pane = focused ?? panes.last { userClose(pane) }
    }

    // MARK: NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        return confirmClose(panes.map(\.closeRisk), .window)
    }

    func windowDidResignKey(_ notification: Notification) { cancelTabDrag() }

    func windowWillClose(_ notification: Notification) {
        cancelTabDrag()
        titleTimer?.invalidate()
        grid.setPanes([])  // ends a pane drag still in progress (and its cursor)
        panes.forEach { $0.shutdown() }
        panes.removeAll()
        host?.windowControllerDidClose(self)
    }
}

/// Asks before quitting or closing cuts something off: a terminal where something is working, or
/// one holding a Claude conversation. True means go ahead. Empty terminals never ask.
enum CloseKind { case pane, window, app }

@MainActor
func confirmClose(_ risks: [PaneView.CloseRisk], _ kind: CloseKind, name: String? = nil) -> Bool {
    let working = risks.filter { $0 == .working }.count
    let talks = risks.filter { $0 == .conversation }.count
    guard working + talks > 0 else { return true }
    func n(_ k: Int, _ one: String, _ many: String) -> String { k == 1 ? "1 \(one)" : "\(k) \(many)" }
    var lines: [String] = []
    let alert = NSAlert()
    switch kind {
    case .app:
        alert.messageText = "Quit Onyx?"
        if working > 0 { lines.append("Something is still working in \(n(working, "terminal", "terminals")); quitting stops it.") }
        lines.append("Next launch can reopen your saved Claude and Codex conversations.")
    case .pane, .window:
        alert.messageText = kind == .window ? "Close this window?" : name.map { "Close \($0)?" } ?? "Close this terminal?"
        if working > 0 {
            lines.append(kind == .pane ? "Something is still working in it (Claude, Codex, or another program); closing stops it."
                                       : "Something is still working in \(n(working, "terminal", "terminals")); closing stops it.")
        }
        if talks > 0 || working > 0 {
            lines.append(kind == .pane
                ? "This terminal will not reopen automatically. Use claude --resume or codex resume to find saved conversations."
                : "These terminals will not reopen automatically. Use claude --resume or codex resume to find saved conversations.")
        }
    }
    alert.informativeText = lines.joined(separator: " ")
    alert.addButton(withTitle: kind == .app ? "Quit" : "Close")
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
}
