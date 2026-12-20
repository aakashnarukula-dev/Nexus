import AppKit
import NexusCore
import SwiftTerm

@MainActor protocol PaneViewDelegate: AnyObject {
    func paneWantsClose(_ pane: PaneView)
    func paneProcessEnded(_ pane: PaneView)
    func paneActivityChanged(_ pane: PaneView)
}

/// One independent terminal: a thin header (title, close) over a SwiftTerm view.
final class PaneView: NSView, @preconcurrency LocalProcessTerminalViewDelegate {
    let terminal: NexusTerminalView
    weak var delegate: PaneViewDelegate?
    /// Header dragging rearranges panes, tears them off, or joins another window.
    var onHeaderDrag: ((PaneView, PaneHeader.DragPhase, NSEvent) -> Void)?
    let header = PaneHeader()
    private var closed = false

    var isFocused = false { didSet { updateFocusLook() } }
    var isPinned = false {
        didSet { if !isPinned { pinnedConversation = nil } }
    }

    private let cwd: String
    private var programTitle: String?
    private var titleOwner: pid_t?  // the program that set `programTitle`
    private var programActivity: (owner: pid_t, isWorking: Bool)?

    /// Builds the view; the shell starts on `start(shell:args:env:)`.
    init(cwd: String, fontSize: CGFloat, scrollbackLines: Int) {
        self.cwd = cwd
        let options = TerminalOptions(scrollback: scrollbackLines, kittyImageCacheLimitBytes: 32 * 1024 * 1024)
        terminal = NexusTerminalView(frame: .zero, options: options)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = Theme.cornerRadius
        layer?.cornerCurve = .continuous

        terminal.font = Theme.font(size: fontSize)
        terminal.nativeBackgroundColor = Theme.background
        terminal.nativeForegroundColor = Theme.foreground
        terminal.caretColor = Theme.cursor
        terminal.installColors(Theme.ansi)
        terminal.optionAsMetaKey = true
        // A blinking line cursor (Terminal.app's vertical bar), also when a program resets the shape.
        terminal.getTerminal().defaultCursorStyle = Theme.cursorStyle
        terminal.getTerminal().setCursorStyle(Theme.cursorStyle)
        terminal.getTerminal().registerOscHandler(code: 7501) { [weak self] bytes in
            self?.receiveProgramActivity(String(decoding: bytes, as: UTF8.self))
        }
        terminal.processDelegate = self
        // No scroll bar (trackpad / wheel still scroll); SwiftTerm gives its width back to the text.
        terminal.subviews.compactMap { $0 as? NSScroller }.forEach { $0.isHidden = true }

        header.title = (cwd as NSString).abbreviatingWithTildeInPath
        header.toolTip = "Drag onto a header to rearrange, away to detach, or into another Nexus window to attach."
        header.onClose = { [weak self] in self?.requestClose() }
        header.onClick = { [weak self] in self?.focus() }
        header.onDrag = { [weak self] phase, event in
            guard let self else { return }
            self.onHeaderDrag?(self, phase, event)
        }
        addSubview(header)
        addSubview(terminal)
        updateFocusLook()
        registerForDraggedTypes([.fileURL, .string])
    }

    func start(shell: String, args: [String], execName: String, env: [String: String]) {
        guard !closed, !terminal.process.running else { return }
        terminal.startProcess(executable: shell, args: args,
                              environment: env.map { "\($0.key)=\($0.value)" },
                              execName: execName, currentDirectory: cwd)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    var showsHeader = true {
        didSet {
            guard oldValue != showsHeader else { return }
            header.isHidden = !showsHeader
            updateFocusLook()
            layoutContents()
        }
    }

    // Resize the live terminal along with its pane so the PTY receives its final rows
    // before the next input or focus event reaches the foreground program.
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutContents()
    }

    private func layoutContents() {
        header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Theme.headerHeight)
        // Inset so the text clears the rounded corners.
        let top = showsHeader ? Theme.headerHeight : Theme.padding
        terminal.frame = CGRect(x: Theme.padding, y: top, width: max(0, bounds.width - Theme.padding * 2),
                                height: max(0, bounds.height - top - Theme.padding))
    }

    /// One Character per cell; emoji and other non-BMP characters resolved through the terminal.
    private func lineText(_ line: BufferLine, trimRight: Bool = false) -> String {
        let t = terminal.getTerminal()
        return line.translateToString(trimRight: trimRight, characterProvider: { t.getCharacter(for: $0) })
    }

    var headerTitle: String { header.title }

    /// Text of the top visible row (tests: did scrolling move the view?).
    func topLine() -> String {
        let t = terminal.getTerminal()
        guard let line = t.getLine(row: 0) else { return "" }
        return lineText(line, trimRight: true)
    }

    func getTerminalSize() -> (cols: Int, rows: Int, lines: Int) {
        let t = terminal.getTerminal()
        return (t.cols, t.rows, t.buffer.yDisp + t.rows)
    }

    /// Non-empty visible lines (tests and snapshots).
    func visibleText() -> [String] {
        let t = terminal.getTerminal()
        return (0..<t.rows).compactMap { t.getLine(row: $0).map { lineText($0, trimRight: true) } }.filter { !$0.isEmpty }
    }

    func focus() { window?.makeFirstResponder(terminal) }

    /// ⌘K: clear screen and scrollback. Ctrl-L (redraw) goes only to the shell or Claude; any
    /// other program (a password prompt, `cat`, an editor) would take it as input.
    func clear() {
        terminal.feed(text: TerminalClear.localSequence)
        let fg = foregroundPid
        if fg == terminal.process.shellPid || (fg.flatMap(executablePath)?.contains("claude") ?? false) {
            terminal.send(TerminalClear.redrawKey)
        }
    }

    /// Leader of the terminal's foreground process group (the program the user is talking to).
    var foregroundPid: pid_t? {
        let fd = terminal.process.childfd
        guard fd >= 0 else { return nil }
        let pgid = tcgetpgrp(fd)
        return pgid > 0 ? pgid : nil
    }

    /// Header text like Terminal.app's: the folder while the shell is in front, otherwise the
    /// running program's own title (or its name).
    func refreshTitle() {
        guard !closed, terminal.process.running else { return }
        let shell = terminal.process.shellPid
        let fg = foregroundPid
        let text: String
        if fg == nil || fg == shell {
            text = currentDirectory(of: shell).map { ($0 as NSString).abbreviatingWithTildeInPath } ?? header.title
        } else if fg == titleOwner, let t = programTitle, !t.isEmpty {
            text = t  // also after Ctrl-Z / fg, when the program doesn't send its title again
        } else {
            text = fg.flatMap { commandName($0) ?? processName($0) } ?? header.title
        }
        if header.title != text { header.title = text }
    }

    func setFontSize(_ size: CGFloat) { terminal.font = Theme.font(size: size) }

    func requestClose() { delegate?.paneWantsClose(self) }

    // MARK: Drag and drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedText(sender.draggingPasteboard) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let text = droppedText(sender.draggingPasteboard) else { return false }
        insertDropped(text)
        return true
    }

    /// Files become their escaped paths (as in Terminal.app); dragged text goes in as is.
    func droppedText(_ pb: NSPasteboard) -> String? {
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty { return DroppedFiles.text(for: urls.map(\.path)) }
        return pb.string(forType: .string).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Sends dropped text like a paste, so Claude turns an image path into an attached image.
    func insertDropped(_ text: String) {
        guard !closed, terminal.process.running else { return }
        focus()
        let bracketed = terminal.getTerminal().bracketedPasteMode
        terminal.send(txt: bracketed ? "\u{1b}[200~" + text + "\u{1b}[201~" : text)
    }

    /// What to reopen this terminal as: the assistant conversation running in it (in its
    /// folder), else the shell's folder.
    func sessionPane(_ claude: ClaudeSessions) -> SessionState.Pane {
        var saved = currentSessionPane(claude)
        if isPinned {
            // Keep the last conversation available when its assistant returns to the shell.
            if saved.codexSession != nil || saved.claudeSession != nil {
                pinnedConversation = saved
            } else if let pinnedConversation {
                saved = pinnedConversation
            }
        }
        saved.isPinned = isPinned
        return saved
    }

    private func currentSessionPane(_ claude: ClaudeSessions) -> SessionState.Pane {
        let shell = terminal.process.shellPid
        guard !closed, terminal.process.running, shell > 0 else { return resuming ?? .init(cwd: cwd, claudeSession: nil, assistant: assistant) }
        if let title = codexSessionTitle, let pid = codexOwner, kill(pid, 0) == 0 {
            if codexSession == nil { codexSession = Self.codex.sessionID(fromTitle: title) }
            return .init(cwd: currentDirectory(of: pid) ?? cwd, claudeSession: nil,
                         assistant: .codex, codexSession: codexSession)
        }
        for pid in childPids(of: shell) {
            if let s = claude.running(pid: pid) {
                resuming = nil
                return .init(cwd: s.cwd, claudeSession: s.id, assistant: .claude)
            }
        }
        // A reopened conversation counts as here until its Claude has been seen running: it may
        // still be starting, or `--resume` may have failed (login expired, Ctrl-C) — either way
        // quitting now must not lose it.
        return resuming ?? .init(cwd: currentDirectory(of: shell) ?? cwd, claudeSession: nil, assistant: assistant)
    }

    /// The saved conversation this pane was reopened to resume, until its assistant is identified.
    var assistant: Assistant? = .claude
    var resuming: SessionState.Pane?
    private var pinnedConversation: SessionState.Pane?

    /// Claude's own records of its sessions, shared by every pane.
    static let claude = ClaudeSessions()
    static let codex = CodexSessions()
    private var codexSessionTitle: String?
    private var codexOwner: pid_t?
    private(set) var codexSession: String?

    /// What closing the pane would cut off, worst first.
    enum CloseRisk: Comparable {
        case none          // bare shell, or a Claude with no messages yet
        case conversation  // an idle Claude holding a conversation
        case working       // Claude answering or waiting for you, or another program running
    }

    var closeRisk: CloseRisk {
        guard !closed, terminal.process.running else { return .none }
        var risk = CloseRisk.none
        for pid in childPids(of: terminal.process.shellPid) {
            guard let s = PaneView.claude.running(pid: pid) else { return .working }
            if s.working { return .working }
            if PaneView.claude.hasTranscript(id: s.id) { risk = .conversation }
        }
        return risk
    }

    /// Something is working in the pane (an idle Claude is not).
    var isBusy: Bool { closeRisk == .working }

    var isWorking: Bool {
        guard !closed, terminal.process.running, let pid = foregroundPid,
              pid != terminal.process.shellPid else { return false }
        if let programActivity, programActivity.owner == pid { return programActivity.isWorking }
        return Self.claude.running(pid: pid)?.activelyWorking ?? false
    }

    private func receiveProgramActivity(_ report: String) {
        if report == "?" {
            terminal.send(txt: "\u{1b}]7501;?\u{1b}\\")
            return
        }
        guard let isWorking = ProgramActivity.isWorking(in: report), let owner = foregroundPid else { return }
        programActivity = (owner, isWorking)
        delegate?.paneActivityChanged(self)
    }

    /// Starts ending the shell and everything under it and returns what must be reaped.
    /// Interactive zsh ignores SIGTERM, so the shell gets SIGHUP; its children get both.
    func beginShutdown() -> PaneProcesses? {
        guard !closed else { return nil }
        closed = true
        let shell = terminal.process.shellPid
        guard terminal.process.running, shell > 0 else { return nil }
        let children = childPids(of: shell)
        children.forEach { kill($0, SIGHUP); kill($0, SIGTERM) }
        kill(shell, SIGHUP)
        terminal.process.terminate()
        return PaneProcesses(shell: shell, children: children)
    }

    /// Ends the pane's processes; the reaping (SIGKILL after 2 s) happens in the background.
    func shutdown() {
        guard let p = beginShutdown() else { return }
        DispatchQueue.global(qos: .utility).async { PaneProcesses.reap([p], within: 2) }
    }

    /// Red outline while a "Close terminal …?" question about this pane is open.
    var markedForClosing = false { didSet { updateFocusLook() } }

    private func updateFocusLook() {
        layer?.borderColor = (markedForClosing ? Theme.danger : isFocused ? Theme.accent : Theme.borderIdle).cgColor
        if markedForClosing {
            layer?.borderWidth = 2
        } else if isFocused {
            layer?.borderWidth = Theme.focusBorderWidth
        } else {
            layer?.borderWidth = showsHeader ? 1 : 0
        }
        header.focused = isFocused
    }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        let pid = foregroundPid
        if let codex = CodexSessions.parseTerminalTitle(title), let pid,
           let owner = ([pid] + childPids(of: pid)).first(where: { commandName($0) == "codex" || processName($0) == "codex" }) {
            if codexSessionTitle != codex.session || codexOwner != owner || codexSession == nil {
                let previous = codexSession ?? resuming?.codexSession
                codexSession = Self.codex.sessionID(fromTitle: codex.session)
                    ?? previous.flatMap { CodexSessions.title(codex.session, matches: $0) ? $0 : nil }
            }
            codexSessionTitle = codex.session
            codexOwner = owner
            resuming = nil
            assistant = .codex
            programTitle = codex.name ?? "codex"
        } else {
            programTitle = title
        }
        titleOwner = pid
        refreshTitle()
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, let url = URL(string: directory), url.isFileURL else { return }
        header.title = (url.path as NSString).abbreviatingWithTildeInPath
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            self.delegate?.paneProcessEnded(self)
        }
    }
}

func executablePath(_ pid: pid_t) -> String? {
    var buf = [CChar](repeating: 0, count: 4096)
    return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
}

/// The name a process was started as (argv[0]), e.g. "claude" for Claude Code, whose file is
/// named after its version ("2.1.296").
func commandName(_ pid: pid_t) -> String? {
    var mib = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
    // Layout: argc, executable path, NUL padding, then argv[0].
    var i = MemoryLayout<Int32>.size
    while i < size, buf[i] != 0 { i += 1 }
    while i < size, buf[i] == 0 { i += 1 }
    var end = i
    while end < size, buf[end] != 0 { end += 1 }
    guard end > i, let arg0 = String(bytes: buf[i..<end], encoding: .utf8) else { return nil }
    let name = (arg0 as NSString).lastPathComponent
    return name.hasPrefix("-") ? String(name.dropFirst()) : name
}

func processName(_ pid: pid_t) -> String? {
    var buf = [CChar](repeating: 0, count: 256)
    return proc_name(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
}

func currentDirectory(of pid: pid_t) -> String? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    return withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
        String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
    }
}

/// A closed pane's shell and its children, to be reaped.
struct PaneProcesses: Sendable {
    let shell: pid_t
    let children: [pid_t]

    /// Waits until every shell is reaped and every child gone, SIGKILLing what is left at the
    /// deadline. One shared deadline, so quitting with many panes takes at most `seconds`.
    static func reap(_ all: [PaneProcesses], within seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        var pending = all.map(\.shell)
        let children = all.flatMap(\.children)
        while true {
            var status: Int32 = 0
            pending.removeAll { waitpid($0, &status, WNOHANG) != 0 }
            if pending.isEmpty && children.allSatisfy({ kill($0, 0) != 0 }) { return }
            if Date() > deadline {
                children.forEach { kill($0, SIGKILL) }
                pending.forEach { kill($0, SIGKILL); waitpid($0, &status, 0) }
                return
            }
            usleep(20_000)
        }
    }
}

/// Direct children of `pid`.
func childPids(of pid: pid_t) -> [pid_t] {
    guard pid > 0 else { return [] }
    var buf = [pid_t](repeating: 0, count: 64)
    let n = proc_listchildpids(pid, &buf, Int32(buf.count * MemoryLayout<pid_t>.size))
    return n > 0 ? Array(buf.prefix(Int(n))).filter { $0 > 0 } : []
}

/// The 24 pt strip above each terminal.
final class PaneHeader: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeButton = HoverButton(title: "×")
    private let dot = ActivityDot(diameter: 6)
    var onClose: (() -> Void)?
    var onClick: (() -> Void)?

    var title: String {
        get { titleLabel.stringValue }
        set { titleLabel.stringValue = newValue }
    }

    var focused = false {
        didSet {
            titleLabel.textColor = focused ? Theme.headerTextFocused : Theme.headerText
            dot.idleColor = focused ? Theme.accent : Theme.dotIdle
        }
    }

    func updateActivity(isWorking: Bool) {
        dot.update(isWorking: isWorking)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.cell?.usesSingleLineMode = true
        addSubview(titleLabel)
        titleLabel.font = Theme.ui(11.5, .semibold)
        titleLabel.textColor = Theme.headerText
        addSubview(dot)
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = "Close terminal (⌘W)"
        addSubview(closeButton)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Coming from another app, a click on the header selects this terminal straight away.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var mouseDownCanMoveWindow: Bool { false }

    /// The title and status dot are part of the drag handle; only the close button takes clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === closeButton || hit.isDescendant(of: closeButton) ? hit : self
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        dot.frame = CGRect(x: 10, y: (h - 6) / 2, width: 6, height: 6)
        closeButton.frame = CGRect(x: bounds.width - 24, y: (h - 18) / 2, width: 18, height: 18)
        titleLabel.frame = CGRect(x: 22, y: (h - 15) / 2, width: max(0, closeButton.frame.minX - 30), height: 15)
    }

    enum DragPhase { case began, moved, ended }
    var onDrag: ((DragPhase, NSEvent) -> Void)?
    private var downEvent: NSEvent?
    private var dragging = false

    override func mouseDown(with event: NSEvent) {
        onClick?()
        downEvent = event
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let downEvent else { return }
        let downAt = downEvent.locationInWindow
        let p = event.locationInWindow
        if !dragging, hypot(p.x - downAt.x, p.y - downAt.y) > 4 {
            dragging = true
            onDrag?(.began, downEvent)
        }
        if dragging { onDrag?(.moved, event) }
    }

    override func mouseUp(with event: NSEvent) {
        if dragging { onDrag?(.ended, event) }
        downEvent = nil
        dragging = false
    }

    override func resetCursorRects() {
        addCursorRect(CGRect(x: 0, y: 0, width: max(0, closeButton.frame.minX - 4), height: bounds.height), cursor: .openHand)
    }

    @objc private func closeTapped() { onClose?() }
}

/// The terminal view. Coming from another app, the first click on a terminal selects it (instead
/// of only bringing Nexus forward); that click is not passed to the program, so it can't move
/// Claude's cursor or start a selection.
final class NexusTerminalView: LocalProcessTerminalView {
    private var activatingClick: Int?  // event number of the click that may bring the window forward
    private var swallowing = false      // that click's down … up is in progress

    // Output can scroll thousands of rows per second. Nexus hides the scrollbar and
    // has no scroll listener, so there's no AppKit control to update for each row.
    override func scrolled(source terminal: Terminal, yDisp: Int) {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        activatingClick = event?.eventNumber
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let activating = activatingClick == event.eventNumber
        activatingClick = nil
        swallowing = activating
        if activating {
            window?.makeFirstResponder(self)
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if swallowing { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if swallowing {
            swallowing = false
            return
        }
        super.mouseUp(with: event)
    }
}

/// Borderless text button that brightens on hover.
final class HoverButton: NSButton {
    var normalColor = Theme.muted { didSet { refresh() } }
    var hoverColor = Theme.headerTextFocused
    var fontSize: CGFloat = 15 { didSet { refresh() } }
    private var hovering = false { didSet { refresh() } }

    convenience init(title: String) {
        self.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 5
        focusRingType = .none
        refresh()
    }

    override var title: String { didSet { refresh() } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    private func refresh() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: hovering ? hoverColor : normalColor,
            .font: Theme.ui(fontSize, .medium),
            .paragraphStyle: style,
        ])
        layer?.backgroundColor = hovering ? Theme.hex(0x1c1c1c).cgColor : NSColor.clear.cgColor
    }
}
