import AppKit
import NexusCore

/// Test hooks, inert unless their env vars are set:
/// - `NEXUS_PANE_COMMAND`: run this instead of Claude in every pane.
/// - `NEXUS_SNAPSHOT=<dir>` + `NEXUS_SCRIPT="n n n w2 s"`: after launch run the steps
///   (`n` new pane, `N` press ⌘N, `S` press ⌘⇧N, `R` press ⌘⇧R, `p`/`P` wait 0.8 s/10 s, `t<i>` type $NEXUS_TYPE_<i> into pane i, `w<i>` close pane i of the last window, `s` snapshot every window to
///   `<dir>/<step>-<window>.png`), then quit.
@MainActor
enum DebugHooks {
    static let env = ProcessInfo.processInfo.environment
    static var paneCommand: String? { env["NEXUS_PANE_COMMAND"] }
    static var mark: (Double, TimeInterval)?

    static func runScriptIfAny(_ app: AppDelegate) {
        guard let dir = env["NEXUS_SNAPSHOT"], let script = env["NEXUS_SCRIPT"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let steps = script.split(separator: " ").map(String.init)
        var i = 0
        func next() {
            guard i < steps.count else { NSApp.terminate(nil); return }
            let step = steps[i]
            i += 1
            switch step.first {
            case "n", "b": app.newPane(nil)
            case "N", "S":
                let shell = step == "S"
                let key = shell ? "N" : "n"
                let shortcut = shell ? "Command-Shift-N" : "Command-N"
                let modifiers: NSEvent.ModifierFlags = shell ? [.command, .shift] : .command
                let action = shell ? #selector(AppDelegate.newShellPane(_:)) : #selector(AppDelegate.newPane(_:))
                let bindings = NSApp.mainMenu?.item(withTitle: "Shell")?.submenu?.items.filter {
                    $0.keyEquivalent.lowercased() == "n"
                } ?? []
                precondition(bindings.count == 2 && bindings.contains {
                    $0.keyEquivalentModifierMask == modifiers && $0.action == action
                }, "Unexpected shortcut mapping for \(shortcut)")
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                               modifierFlags: modifiers, timestamp: 0,
                                               windowNumber: app.windowControllers.last?.window?.windowNumber ?? 0,
                                               context: nil, characters: key, charactersIgnoringModifiers: key,
                                               isARepeat: false, keyCode: 45) {
                    let handled = NSApp.mainMenu?.performKeyEquivalent(with: event) == true
                    precondition(handled, "\(shortcut) must open a terminal")
                    if shell {
                        precondition(app.windowControllers.last?.focused?.assistant == nil,
                                     "Command-Shift-N must open a plain shell")
                    }
                    let paneCounts = app.windowControllers.map { String($0.panes.count) }.joined(separator: ",")
                    app.report(dir, "\(shortcut): windows=\(app.windowControllers.count), panes=\(paneCounts)")
                }
            case "R":
                let paneCount = app.windowControllers.flatMap(\.panes).count
                guard let window = app.windowControllers.last?.window,
                      let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                                   modifierFlags: [.command, .shift], timestamp: 0,
                                                   windowNumber: window.windowNumber, context: nil,
                                                   characters: "R", charactersIgnoringModifiers: "R",
                                                   isARepeat: false, keyCode: 15) else {
                    preconditionFailure("Command-Shift-R check needs a terminal window")
                }
                NSApp.sendEvent(event)
                precondition(app.windowControllers.flatMap(\.panes).count == paneCount + 1
                             && app.windowControllers.last?.focused?.assistant == .codex,
                             "Command-Shift-R must open a new Codex terminal")
                app.report(dir, "Command-Shift-R opened a new Codex terminal")
            case "a": app.newClaudePane(nil)
            case "w": if let k = Int(step.dropFirst()) { app.closePane(at: k) }
            case "s": app.snapshot(to: dir, step: i)
            case "e": app.checkCodexSessions(dir)
            case "t": if let k = Int(step.dropFirst()), let text = env["NEXUS_TYPE_\(k)"] { app.type(text, intoPane: k) }
            case "k":  // k<pane>.<text id>: type $NEXUS_TYPE_<text id> into <pane> as key events
                let parts = step.dropFirst().split(separator: ".")
                if parts.count == 2, let k = Int(parts[0]), let text = env["NEXUS_TYPE_\(parts[1])"] { app.keyType(text, intoPane: k) }
            case "c": if let k = Int(step.dropFirst()) { app.keyControl("c", intoPane: k) }
            case "z": if let k = Int(step.dropFirst()) { app.keyControl("z", intoPane: k) }
            case "K": app.clearPane(nil)
            case "+": app.biggerFont(nil)
            case "-": app.smallerFont(nil)
            case "m": app.measure(dir: dir)
            case "V": if let k = Int(step.dropFirst()) { app.pasteInto(pane: k) }
            case "r": app.resizeLast(to: CGSize(width: 900, height: 560))
            case "d": app.dragFirstDivider(by: Double(step.dropFirst()) ?? 100)
            case "g":  // g<from>.<to>: grab pane <from> by its header and hold it over place <to>
                let parts = step.dropFirst().split(separator: ".").compactMap { Int($0) }
                if parts.count == 2 { app.grabPane(parts[0], over: parts[1]) }
            case "u": app.releasePane()
            case "h":
                Task { @MainActor in
                    await app.checkPaneDrag()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: next)
                }
                return
            case "l": app.checkPaneLayout()
            case "B":
                Task { @MainActor in
                    await app.checkTabLayout(dir)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: next)
                }
                return
            case "T": app.checkTabTearOff(dir)
            case "i": if let k = Int(step.dropFirst()) { app.checkTabPin(at: k, dir: dir) }
            case "F":  // switch to Finder, so Nexus is in the background
                NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }?.activate()
            case "C":  // C<pane>: one click in the middle of pane <pane>'s terminal, through the window
                if let k = Int(step.dropFirst()) { app.click(pane: k) }
            case "O":  // O<pane>: drag pane <pane> of the last window out to the left of it and let go
                if let k = Int(step.dropFirst()) { app.dragPaneOut(k, intoFirstWindow: false) }
            case "J":  // J<pane>: drag pane <pane> of the last window onto the first window and let go
                if let k = Int(step.dropFirst()) { app.dragPaneOut(k, intoFirstWindow: true) }
            case "Q":  // release, and at once grab pane 1 over place 0 (a grab during the drop animation)
                app.releasePane()
                app.grabPane(1, over: 0)
            case "X": kill(getpid(), SIGKILL)  // force quit
            case "D":  // D<pane>: drop the files in $NEXUS_DROP (":"-separated) on pane <pane>
                if let k = Int(step.dropFirst()), let c = app.windowControllers.last, c.panes.indices.contains(k) {
                    // Through a pasteboard, as a real drag delivers files (or text, via $NEXUS_DROP_TEXT).
                    let pb = NSPasteboard(name: NSPasteboard.Name("nexus-test-drop"))
                    pb.clearContents()
                    if let text = env["NEXUS_DROP_TEXT"] {
                        pb.setString(text, forType: .string)
                    } else {
                        pb.writeObjects((env["NEXUS_DROP"] ?? "").split(separator: ":").map { NSURL(fileURLWithPath: String($0)) })
                    }
                    if let text = c.panes[k].droppedText(pb) { c.panes[k].insertDropped(text) }
                }
            case "W": if let k = Int(step.dropFirst()) { app.scrollUp(pane: k) }
            default: break
            }
            let delay = step == "l" ? 6 : step == "s" ? 0.2 : step == "P" ? 10 : 0.8
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: next)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: next)
    }
}

extension AppDelegate {
    func checkTabPin(at index: Int, dir: String) {
        guard let controller = windowControllers.last, let window = controller.window,
              controller.panes.indices.contains(index) else { preconditionFailure("Pin check needs a tab") }
        if !controller.showsTabs { controller.setTabsVisible(true) }
        let pane = controller.panes[index]
        let wasPinned = pane.isPinned
        let pid = pane.terminal.process.shellPid
        func tabForPane() -> TerminalTab {
            controller.topBar.subviews.compactMap { $0 as? TerminalTab }.first { $0.pane === pane }!
        }
        let tab = tabForPane()
        tab.layoutSubtreeIfNeeded()
        let click = CGPoint(x: tab.bounds.midX, y: tab.bounds.midY)
        let event = mouseEvent(.rightMouseDown, tab.convert(click, to: nil), window)
        guard let menu = tab.hitTest(tab.convert(click, to: controller.topBar))?.menu(for: event) else {
            preconditionFailure("Right-clicking the tab body must provide a menu")
        }
        precondition(menu.items.first?.title == (wasPinned ? "Unpin Tab" : "Pin Tab"))
        menu.performActionForItem(at: 0)

        precondition(pane.isPinned != wasPinned && pane.terminal.process.shellPid == pid && pane.terminal.process.running)
        let destination = pane.isPinned ? 0 : controller.panes.filter(\.isPinned).count
        precondition(controller.panes[destination] === pane && controller.grid.panes == controller.panes)
        let hasIcon = tabForPane().subviews.contains { view in
            guard let icon = view as? NSImageView else { return false }
            return icon.image != nil && !icon.isHidden
        }
        precondition(hasIcon == pane.isPinned, "The tab icon must reflect the pin")
        if DebugHooks.env["NEXUS_HOME"] != nil {
            let saved = SessionState.load(paths)?.windows.last?.panes.map(\.isPinned)
            precondition(saved == controller.panes.map(\.isPinned), "Pin changes must be saved immediately")
        }
        report(dir, "PASS: tab \(wasPinned ? "unpinned" : "pinned") via context menu, correct position and icon, same running terminal")
    }

    func checkTabLayout(_ dir: String) async {
        guard let controller = windowControllers.last, let window = controller.window, controller.panes.count == 2 else {
            preconditionFailure("Tab layout check needs two test terminals")
        }
        let panes = controller.panes
        let pids = panes.map { $0.terminal.process.shellPid }
        dragFirstDivider(by: 90)
        let frames = panes.map(\.frame)
        let columns = controller.grid.columnCounts
        controller.focusPane(at: 1)

        let bar = controller.topBar
        let togglePoint = bar.convert(CGPoint(x: bar.bounds.width - 26, y: bar.bounds.midY), to: bar.superview)
        guard let toggle = bar.hitTest(togglePoint) as? NSButton, toggle.image != nil else {
            preconditionFailure("Layout icon must be visible and clickable at the top right")
        }
        func assertSelected(_ pane: PaneView) {
            precondition(controller.showsTabs && controller.focused === pane && window.firstResponder === pane.terminal)
            precondition(controller.panes.filter { !$0.isHidden } == [pane])
            precondition(pane.header.isHidden && pane.frame == controller.grid.bounds.insetBy(dx: Theme.margin, dy: Theme.margin))
        }

        toggle.performClick(nil)
        assertSelected(panes[1])
        let firstTab = bar.subviews.compactMap { $0 as? TerminalTab }.first!
        firstTab.layoutSubtreeIfNeeded()
        let tabPoint = firstTab.convert(CGPoint(x: firstTab.bounds.midX, y: firstTab.bounds.midY), to: bar)
        let tabButton = firstTab.hitTest(tabPoint) as? NSButton
        tabButton?.performClick(nil)
        assertSelected(panes[0])

        let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil, characters: "2",
                                        charactersIgnoringModifiers: "2", isARepeat: false, keyCode: 19)!
        precondition(NSApp.mainMenu?.performKeyEquivalent(with: shortcut) == true)
        assertSelected(panes[1])
        snapshot(to: dir, step: 90)
        toggle.performClick(nil)
        precondition(!controller.showsTabs && controller.focused === panes[1])
        precondition(controller.grid.columnCounts == columns && controller.panes.map(\.frame) == frames)
        precondition(panes.allSatisfy { !$0.isHidden && !$0.header.isHidden && $0.terminal.process.running })
        precondition(panes.map { $0.terminal.process.shellPid } == pids)

        toggle.performClick(nil)
        for _ in 0..<4 { newShellPane(nil) }
        precondition(Array(controller.panes.prefix(2)) == panes && controller.panes.count == 6)
        assertSelected(controller.panes[5])
        snapshot(to: dir, step: 91)
        try? await Task.sleep(for: .milliseconds(50))

        let original = controller.panes
        let originalPIDs = original.map { $0.terminal.process.shellPid }
        let sixTabs = bar.subviews.compactMap { $0 as? TerminalTab }
        let slots = sixTabs.map(\.frame)
        func send(_ type: NSEvent.EventType, _ point: CGPoint) {
            window.sendEvent(mouseEvent(type, point, window))
        }
        func checkSlide(_ tab: TerminalTab, from start: CGFloat, to end: CGFloat) async {
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            precondition(tab.layer?.animationKeys()?.isEmpty == false, "Expected a tab slide")
            CATransaction.flush()
            let deadline = CACurrentMediaTime() + 0.16
            var positions: [CGFloat] = []
            repeat {
                try? await Task.sleep(for: .milliseconds(16))
                let x = tab.presentedFrame.minX
                if x > min(start, end) + 1 && x < max(start, end) - 1 { return }
                positions.append(x)
            } while CACurrentMediaTime() < deadline
            preconditionFailure("Expected the tab to slide from \(start) to \(end), sampled \(positions)")
        }
        let start = sixTabs[0].convert(CGPoint(x: 28, y: 12), to: nil)
        let end = sixTabs[5].convert(CGPoint(x: sixTabs[5].bounds.width * 0.7, y: 12), to: nil)
        let outside = CGPoint(x: end.x, y: end.y - 20)
        send(.leftMouseDown, start)
        send(.leftMouseUp, start)
        assertSelected(original[0])
        send(.leftMouseDown, start)
        let halfway = CGPoint(x: start.x + (slots[1].minX - slots[0].minX) * 0.7, y: start.y)
        send(.leftMouseDragged, halfway)
        precondition(abs(sixTabs[0].frame.minX - slots[0].minX - (halfway.x - start.x)) < 1,
                     "The grabbed tab must stay under the pointer")
        precondition(sixTabs[1].frame == slots[0] && controller.panes == original,
                     "Neighbors must make room while the original order stays uncommitted")
        await checkSlide(sixTabs[1], from: slots[1].minX, to: slots[0].minX)
        send(.leftMouseDragged, end)
        precondition(sixTabs[0].frame == slots[5] && sixTabs[5].frame == slots[4] && controller.panes == original)
        precondition(sixTabs[0].alphaValue == 1, "Keep the tab visible above the moving neighbors")
        snapshot(to: dir, step: 92)
        send(.leftMouseDragged, outside)
        send(.leftMouseUp, outside)
        precondition(sixTabs.map(\.frame) == slots && controller.panes == original)

        send(.leftMouseDown, start)
        send(.leftMouseDragged, end)
        NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        send(.leftMouseDragged, end)
        send(.leftMouseUp, end)
        precondition(sixTabs.map(\.frame) == slots && controller.panes == original)

        send(.leftMouseDown, start)
        let nearEndX = slots[5].minX - (slots[5].minX - slots[4].minX) * 0.25
        let nearEnd = CGPoint(x: start.x + nearEndX - slots[0].minX, y: start.y)
        send(.leftMouseDragged, nearEnd)
        precondition(abs(sixTabs[0].frame.minX - nearEndX) < 1, "Re-grabbing after Escape must track the new press")
        send(.leftMouseUp, nearEnd)
        precondition(controller.panes == Array(original.dropFirst()) + [original[0]])
        precondition(controller.grid.panes == controller.panes && controller.grid.columnCounts == GridLayout.columns(for: 6))
        await checkSlide(sixTabs[0], from: nearEndX, to: slots[5].minX)
        assertSelected(original[0])
        precondition(NSApp.mainMenu?.performKeyEquivalent(with: shortcut) == true)
        assertSelected(original[2])
        send(.leftMouseDown, end)
        send(.leftMouseDragged, start)
        send(.leftMouseUp, start)
        precondition(controller.panes == original && controller.grid.panes == original)
        assertSelected(original[2])
        precondition(original.map { $0.terminal.process.shellPid } == originalPIDs)
        precondition(original.allSatisfy { $0.terminal.process.running })

        controller.focusPane(at: 5)
        controller.close(controller.panes[5])
        assertSelected(controller.panes[4])
        controller.close(panes[0])
        assertSelected(controller.panes[3])
        report(dir, "PASS: layout, pointer tracking, animated tab shifts and drop, drag in both directions, Escape, live shells, shortcuts, add and close")
    }

    func checkTabTearOff(_ dir: String) {
        guard let source = windowControllers.last, let window = source.window, source.panes.count == 3 else {
            preconditionFailure("Tab tear-off check needs three test terminals")
        }
        let panes = source.panes
        let pids = panes.map { $0.terminal.process.shellPid }
        source.setTabsVisible(true, selecting: 2)

        func grab(_ pane: PaneView, in controller: WindowController) -> CGPoint {
            let tab = controller.topBar.subviews.compactMap { $0 as? TerminalTab }.first { $0.pane === pane }!
            tab.layoutSubtreeIfNeeded()
            return tab.convert(CGPoint(x: 28, y: 12), to: nil)
        }
        func send(_ type: NSEvent.EventType, _ point: CGPoint) {
            window.sendEvent(mouseEvent(type, point, window))
        }
        func previewIsVisible() -> Bool {
            NSApp.windows.contains { $0 is TabDragWindow && $0.isVisible }
        }

        let start = grab(panes[0], in: source)
        let below = CGPoint(x: start.x + 100, y: start.y - 95)
        precondition(window.frame.contains(window.convertPoint(toScreen: below)))
        send(.leftMouseDown, start)
        send(.leftMouseDragged, below)
        precondition(previewIsVisible() && source.panes == panes && panes[0].window is TabDragWindow,
                     "The live terminal must follow the pointer before release")
        send(.leftMouseDragged, start)
        send(.leftMouseUp, start)
        precondition(!previewIsVisible() && windowControllers.count == 1 && panes[0].superview === source.grid)

        send(.leftMouseDown, start)
        send(.leftMouseDragged, below)
        send(.leftMouseUp, below)
        guard windowControllers.count == 2, let firstDetached = windowControllers.last,
              let detachedWindow = firstDetached.window else {
            preconditionFailure("Pulling below the tab strip must create a standalone window")
        }
        precondition(firstDetached.showsTabs && firstDetached.panes == [panes[0]] && firstDetached.focused === panes[0])
        precondition(source.panes == [panes[1], panes[2]] && source.focused === panes[2])
        precondition(!previewIsVisible())

        let returnPoint = window.convertPoint(toScreen: grab(panes[2], in: source))
        let dock = detachedWindow.convertPoint(fromScreen: returnPoint)
        func dragBackToStrip() {
            let grabPoint = grab(panes[0], in: firstDetached)
            detachedWindow.sendEvent(mouseEvent(.leftMouseDown, grabPoint, detachedWindow))
            detachedWindow.sendEvent(mouseEvent(.leftMouseDragged, dock, detachedWindow))
            let stripHasIncomingTab = source.topBar.subviews.compactMap { $0 as? TerminalTab }.contains { $0.pane === panes[0] }
            precondition(stripHasIncomingTab && !previewIsVisible() && detachedWindow.alphaValue == 0,
                         "The destination strip makes room while the detached window is hidden")
            precondition(source.panes == [panes[1], panes[2]] && panes[0].window is TabDragWindow,
                         "Docking remains provisional until release")
        }

        dragBackToStrip()
        NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: detachedWindow.windowNumber, context: nil,
                                        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                        isARepeat: false, keyCode: 53)!)
        detachedWindow.sendEvent(mouseEvent(.leftMouseUp, dock, detachedWindow))
        precondition(detachedWindow.alphaValue == 1 && panes[0].superview === firstDetached.grid
                     && source.panes == [panes[1], panes[2]])
        dragBackToStrip()
        detachedWindow.sendEvent(mouseEvent(.leftMouseUp, dock, detachedWindow))
        precondition(windowControllers.count == 1 && source.panes == [panes[1], panes[0], panes[2]]
                     && source.focused === panes[0] && panes[0].superview === source.grid)

        window.makeKeyAndOrderFront(nil)
        let next = grab(panes[2], in: source)
        let outside = CGPoint(x: -80, y: next.y)
        send(.leftMouseDown, next)
        send(.leftMouseDragged, outside)
        precondition(previewIsVisible())
        send(.leftMouseUp, outside)
        guard windowControllers.count == 2, let secondDetached = windowControllers.last else {
            preconditionFailure("Dropping outside the source window must detach the tab")
        }
        precondition(secondDetached.showsTabs && secondDetached.panes == [panes[2]])
        precondition(source.panes == [panes[1], panes[0]] && source.focused === panes[0])
        precondition(panes.allSatisfy { $0.terminal.process.running } && panes.map { $0.terminal.process.shellPid } == pids)
        precondition(!previewIsVisible())
        if DebugHooks.env["NEXUS_HOME"] != nil {
            let saved = SessionState.load(paths)?.windows
            precondition(saved?.map { $0.panes.count } == [2, 1] && saved?.map(\.selectedTab) == [1, 0])
        }
        report(dir, "PASS: live tab tear-off, return while dragging, docking preview and Escape, exact insertion slot, original shells, saved windows")
    }

    /// Exercise the actual Command-N menu action while preserving every live terminal.
    func checkPaneLayout() {
        Task { @MainActor in
            guard let controller = windowControllers.last, controller.panes.count == 1 else {
                preconditionFailure("Layout check needs one test pane")
            }
            let dir = DebugHooks.env["NEXUS_SNAPSHOT"] ?? ""
            var created = controller.panes
            for count in 2...7 {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                                            timestamp: 0, windowNumber: controller.window!.windowNumber,
                                            context: nil, characters: "n", charactersIgnoringModifiers: "n",
                                            isARepeat: false, keyCode: 45)!
                precondition(NSApp.mainMenu?.performKeyEquivalent(with: event) == true,
                             "Command-N must invoke the New Terminal menu item")
                try? await Task.sleep(for: .milliseconds(300))
                if count == 7 {
                    precondition(windowControllers.count == 2 && windowControllers.last?.panes.count == 1,
                                 "Only the seventh terminal opens a second window")
                    break
                }
                precondition(windowControllers.count == 1 && controller.panes.count == count,
                             "The first six terminals must share one window")
                created.append(controller.focused!)
                let expected = count <= 3 ? created : (0..<3).flatMap { column in
                    column + 3 < count ? [created[column], created[column + 3]] : [created[column]]
                }
                precondition(controller.panes == expected, "New panes must fill below the top row from left to right")
                precondition(controller.grid.columnCounts == GridLayout.columns(for: count), "Default column counts")
                let top = created.prefix(3)
                precondition(top.allSatisfy { $0.frame.maxY == created[0].frame.maxY }, "Top row stays at the top")
                if count >= 3 {
                    precondition(created[0].frame.maxX < created[1].frame.minX
                                 && created[1].frame.maxX < created[2].frame.minX, "Three top panes sit side by side")
                }
                if count >= 4 {
                    for i in 3..<count {
                        precondition(created[i].frame.minX == created[i - 3].frame.minX
                                     && created[i].frame.maxY < created[i - 3].frame.minY,
                                     "Each new lower pane sits below its original top pane")
                    }
                }
                precondition(created.allSatisfy { $0.terminal.process.running }, "Reflow must keep every shell alive")
                snapshot(to: dir, step: 200 + count)
                if count == 4 {
                    let window = controller.window!
                    let lower = created[3]
                    let topFrames = top.map(\.frame)
                    let pids = created.map { $0.terminal.process.shellPid }
                    for column in [1, 2, 0] {
                        let grab = lower.header.convert(CGPoint(x: 60, y: 10), to: nil)
                        let target = created[column].frame
                        let y = column == 2 ? target.maxY - Theme.headerHeight / 2 : target.midY
                        let drop = controller.grid.convert(CGPoint(x: target.midX, y: y), to: nil)
                        window.sendEvent(mouseEvent(.leftMouseDown, grab, window))
                        window.sendEvent(mouseEvent(.leftMouseDragged, drop, window))
                        window.sendEvent(mouseEvent(.leftMouseUp, drop, window))
                        precondition(zip(top, topFrames).allSatisfy { pane, frame in
                            pane.frame.minX == frame.minX && pane.frame.maxY == frame.maxY
                        }, "Moving the lower pane must keep all three top panes in place")
                        precondition(lower.frame.minX == target.minX && lower.frame.maxY < created[column].frame.minY,
                                     "The lower pane must stack beneath the selected pane")
                        precondition(created.map { $0.terminal.process.shellPid } == pids
                                     && created.allSatisfy { $0.terminal.process.running }, "Every shell must survive the move")
                    }
                    report(dir, "PASS: fourth terminal moved under middle, right and left panes with top row and shell PIDs preserved")
                }
                if count == 6 {
                    let middle = created[1], lower = created[4]
                    let fullColumn = middle.frame.union(lower.frame)
                    let halfRows = middle.getTerminalSize().rows
                    let neighbors = [created[0], created[3], created[2], created[5]]
                    let neighborFrames = neighbors.map(\.frame)
                    let pid = middle.terminal.process.shellPid
                    controller.close(lower)
                    precondition(controller.grid.columnCounts == [2, 1, 2] && middle.frame == fullColumn,
                                 "Closing the middle lower pane must expand its sibling in place")
                    precondition(neighbors.map(\.frame) == neighborFrames, "Other columns must retain their geometry")
                    let rows = middle.getTerminalSize().rows
                    var size = winsize()
                    precondition(ioctl(middle.terminal.process.childfd, TIOCGWINSZ, &size) == 0
                                 && Int(size.ws_row) == rows && rows >= 2 * halfRows,
                                 "The running terminal must see the expanded row count immediately")
                    precondition(middle.terminal.process.running && middle.terminal.process.shellPid == pid,
                                 "Expanding must preserve the running terminal")
                    report(dir, "PASS: closing the lower middle pane expands the original shell from \(halfRows) to \(rows) rows")
                    controller.addPane(assistant: nil)
                }
            }
            report(dir, "PASS: Command-N creates three columns, fills panes 4–6 below left to right, preserves live shells, opens a new window only for pane 7")
        }
    }

    /// Real-CLI regression: validate identities observed over the PTY, not just restored state.
    func checkCodexSessions(_ dir: String) {
        guard let expected = DebugHooks.env["NEXUS_EXPECT_CODEX_IDS"]?.split(separator: ",").map(String.init) else {
            preconditionFailure("Codex check needs NEXUS_EXPECT_CODEX_IDS")
        }
        let panes = windowControllers.flatMap(\.panes)
        precondition(panes.map(\.codexSession) == expected.map(Optional.init),
                     "Every pane must observe its own Codex conversation ID")
        precondition(panes.allSatisfy { CodexSessions.parseTerminalTitle($0.headerTitle) == nil },
                     "Conversation IDs must not become pane labels")
        if let names = DebugHooks.env["NEXUS_EXPECT_CODEX_TITLES"]?.split(separator: ",").map(String.init) {
            precondition(panes.map(\.headerTitle) == names, "Each pane must show its own Codex task title")
        }
        precondition(panes.allSatisfy { !$0.visibleText().contains { $0.contains("Resume a previous session") } },
                     "Known conversations must bypass the picker")
        saveSession()
        precondition(SessionState.load(paths)?.windows.flatMap(\.panes).map(\.codexSession) == expected.map(Optional.init),
                     "Observed Codex identities must survive session persistence")
        report(dir, "PASS: \(windowControllers.count) windows, \(panes.count) distinct Codex sessions observed over PTY, picker bypassed, IDs persisted")
    }

    func closePane(at index: Int) {
        guard let c = windowControllers.last, c.panes.indices.contains(index) else { return }
        c.close(c.panes[index])
    }

    func report(_ dir: String, _ line: String) {
        print(line)
        let url = URL(fileURLWithPath: dir + "/report.txt")
        let data = Data((line + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: url) }
    }

    /// Types `text` as real key events (the keyboard path), "\n" pressing Return.
    func keyType(_ text: String, intoPane index: Int) {
        guard let c = windowControllers.last, c.panes.indices.contains(index), let w = c.window else { return }
        c.panes[index].focus()
        for ch in text {
            let isReturn = ch == "\n"
            let chars = isReturn ? "\r" : String(ch)
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: w.windowNumber, context: nil, characters: chars,
                                        charactersIgnoringModifiers: chars, isARepeat: false, keyCode: isReturn ? 36 : 0) {
                w.sendEvent(e)
            }
        }
    }

    func keyControl(_ letter: Character, intoPane index: Int) {
        guard let c = windowControllers.last, c.panes.indices.contains(index), let w = c.window,
              let code = letter.asciiValue else { return }
        c.panes[index].focus()
        let keyCodes: [Character: UInt16] = ["c": 8, "z": 6]
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control], timestamp: 0,
                                    windowNumber: w.windowNumber, context: nil,
                                    characters: String(UnicodeScalar(code - 96)),
                                    charactersIgnoringModifiers: String(letter), isARepeat: false, keyCode: keyCodes[letter] ?? 0) {
            w.sendEvent(e)
        }
    }

    /// Puts $NEXUS_PASTE on the pasteboard and pastes it into pane `index` via the Edit menu path.
    func pasteInto(pane index: Int) {
        guard let c = windowControllers.last, c.panes.indices.contains(index) else { return }
        let saved = NSPasteboard.general.string(forType: .string)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(DebugHooks.env["NEXUS_PASTE"] ?? "", forType: .string)
        c.panes[index].focus()
        // Straight to the focused terminal: during scripted runs Nexus is not the active app, so
        // there is no key window for NSApp.sendAction to route through.
        _ = c.window?.firstResponder?.tryToPerform(#selector(NSText.paste(_:)), with: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            NSPasteboard.general.clearContents()
            if let saved { NSPasteboard.general.setString(saved, forType: .string) }
        }
    }

    /// First call marks a start; each later call reports the app's CPU use since then and its memory.
    func measure(dir: String) {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        let cpu = Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        let now = ProcessInfo.processInfo.systemUptime
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        if let (cpu0, t0) = DebugHooks.mark {
            var vm = task_vm_info_data_t()
            var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &vm) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount) }
            }
            report(dir, String(format: "measure: app CPU %.1f%% over %.0f s, RSS %.0f MB, footprint %.0f MB", (cpu - cpu0) / (now - t0) * 100, now - t0,
                               Double(info.resident_size) / 1_048_576, Double(vm.phys_footprint) / 1_048_576))
        }
        DebugHooks.mark = (cpu, now)
    }

    func resizeLast(to size: CGSize) {
        guard let w = windowControllers.last?.window else { return }
        w.setFrame(NSRect(origin: w.frame.origin, size: size), display: true)
    }

    /// Types `text` into pane `index` of the last window, then presses Return.
    func type(_ text: String, intoPane index: Int) {
        guard let c = windowControllers.last, c.panes.indices.contains(index) else { return }
        let t = c.panes[index].terminal
        t.send(txt: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { t.send(txt: "\r") }
    }

    /// Drags the divider right of the first pane horizontally by `dx` points.
    func dragFirstDivider(by dx: Double) {
        guard let c = windowControllers.last, let w = c.window, let first = c.panes.first else { return }
        let gridPoint = CGPoint(x: first.frame.maxX + 0.5, y: first.frame.midY)
        let start = c.grid.convert(gridPoint, to: nil)
        func ev(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        c.grid.mouseDown(with: ev(.leftMouseDown, start))
        c.grid.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: start.x + dx, y: start.y)))
        c.grid.mouseUp(with: ev(.leftMouseUp, CGPoint(x: start.x + dx, y: start.y)))
        c.grid.layoutSubtreeIfNeeded()
    }

    private static var held: (PaneHeader, NSWindow, CGPoint)?

    /// Presses on pane `from`'s header and drags (without releasing) to the centre of place `to`.
    func grabPane(_ from: Int, over to: Int) {
        guard let c = windowControllers.last, let w = c.window, c.panes.indices.contains(from), c.panes.indices.contains(to) else { return }
        let header = c.panes[from].header
        let start = header.convert(CGPoint(x: 60, y: 10), to: nil)
        let f = c.panes[to].frame
        let end = c.grid.convert(CGPoint(x: f.midX, y: f.maxY - Theme.headerHeight / 2), to: nil)
        header.mouseDown(with: mouseEvent(.leftMouseDown, start, w, modifiers: []))
        for k in 1...10 {
            let t = CGFloat(k) / 10
            header.mouseDragged(with: mouseEvent(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), w, modifiers: []))
        }
        AppDelegate.held = (header, w, end)
    }

    func dragPaneOut(_ index: Int, intoFirstWindow: Bool) {
        guard let c = windowControllers.last, let w = c.window, c.panes.indices.contains(index) else { return }
        let header = c.panes[index].header
        let start = header.convert(CGPoint(x: 60, y: 10), to: nil)
        var end = CGPoint(x: -250, y: start.y)  // window coordinates, left of the window
        if intoFirstWindow, let first = windowControllers.first?.window {
            end = w.convertPoint(fromScreen: CGPoint(x: first.frame.midX, y: first.frame.midY))
        }
        header.mouseDown(with: mouseEvent(.leftMouseDown, start, w, modifiers: []))
        for k in 1...10 {
            let t = CGFloat(k) / 10
            header.mouseDragged(with: mouseEvent(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), w, modifiers: []))
        }
        header.mouseUp(with: mouseEvent(.leftMouseUp, end, w))
    }

    func click(pane index: Int) {
        guard let c = windowControllers.last, let w = c.window, c.panes.indices.contains(index) else { return }
        let t = c.panes[index].terminal
        let p = t.convert(CGPoint(x: t.bounds.midX, y: t.bounds.midY), to: nil)
        report(DebugHooks.env["NEXUS_SNAPSHOT"] ?? "", "click: window key=\(w.isKeyWindow) app active=\(NSApp.isActive)")
        w.sendEvent(mouseEvent(.leftMouseDown, p, w))
        w.sendEvent(mouseEvent(.leftMouseUp, p, w))
    }

    func releasePane() {
        guard let (header, w, p) = AppDelegate.held else { return }
        AppDelegate.held = nil
        header.mouseUp(with: mouseEvent(.leftMouseUp, p, w))
    }

    private func mouseEvent(_ type: NSEvent.EventType, _ p: CGPoint, _ w: NSWindow,
                            modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: modifiers, timestamp: 0, windowNumber: w.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    /// Regression through AppKit's hit testing and event dispatch, using only disposable test panes.
    func checkPaneDrag() async {
        guard let source = windowControllers.last, let window = source.window, source.panes.count == 2 else {
            preconditionFailure("Pane drag check needs two test panes")
        }
        let pane = source.panes[0]
        let other = source.panes[1]
        let pid = pane.terminal.process.shellPid
        let dir = DebugHooks.env["NEXUS_SNAPSHOT"] ?? ""
        let header = pane.header
        func headerPoint() -> CGPoint { header.convert(CGPoint(x: 60, y: 10), to: nil) }
        func send(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) {
            window.sendEvent(mouseEvent(type, point, window))
        }
        func pause() async { try? await Task.sleep(for: .milliseconds(350)) }
        func alive() {
            precondition(pane.terminal.process.running && pane.terminal.process.shellPid == pid,
                         "Same running shell must survive every drag")
        }
        let start = headerPoint()
        let titlePoint = header.convert(CGPoint(x: 60, y: 10), to: pane)
        precondition(header.hitTest(titlePoint) === header, "Title must receive header drags")
        let closePoint = header.convert(CGPoint(x: header.bounds.maxX - 15, y: 10), to: pane)
        precondition(header.hitTest(closePoint) is NSButton, "Close button must still receive clicks")
        send(.leftMouseDown, start, in: window)
        send(.leftMouseUp, start, in: window)
        precondition(windowControllers.count == 1 && source.panes.count == 2, "Click must not detach")

        // Normal dragging over another header reorders, without modifiers or a new window.
        let destination = other.header.convert(CGPoint(x: 60, y: 10), to: nil)
        send(.leftMouseDown, start, in: window)
        send(.leftMouseDragged, destination, in: window)
        send(.leftMouseUp, destination, in: window)
        await pause()
        precondition(source.panes[1] === pane && windowControllers.count == 1, "Header drag must reorder")
        alive()

        // Pull outside the grid, then return before releasing.
        var grab = headerPoint()
        var away = CGPoint(x: -80, y: grab.y)
        send(.leftMouseDown, grab, in: window)
        send(.leftMouseDragged, away, in: window)
        precondition(pane.alphaValue == 0, "Floating preview must replace source pane")
        send(.leftMouseDragged, grab, in: window)
        send(.leftMouseUp, grab, in: window)
        await pause()
        precondition(windowControllers.count == 1 && pane.alphaValue == 1, "Returning must restore source")

        // Escape cancels a floating drag, including its insertion preview and cursor state.
        grab = headerPoint()
        away = CGPoint(x: -80, y: grab.y)
        send(.leftMouseDown, grab, in: window)
        send(.leftMouseDragged, away, in: window)
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                      charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        NSApp.sendEvent(escape)
        send(.leftMouseUp, away, in: window)
        await pause()
        precondition(windowControllers.count == 1 && pane.alphaValue == 1, "Escape must cancel detach")

        // Leaving the source grid detaches; crossing terminal content does not.
        grab = headerPoint()
        away = CGPoint(x: -80, y: grab.y)
        send(.leftMouseDown, grab, in: window)
        send(.leftMouseDragged, away, in: window)
        precondition(!window.frame.contains(window.convertPoint(toScreen: away)), "Detach drop leaves source")
        await pause()
        snapshot(to: dir, step: 100)
        for panel in NSApp.windows where panel is NSPanel && panel.isVisible {
            if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/floating.png"))
            }
        }
        send(.leftMouseUp, away, in: window)
        await pause()
        precondition(windowControllers.count == 2, "Pulling away must detach")
        precondition(source.panes.count == 1 && source.panes[0] === other, "Other pane stays in source")
        guard let detached = windowControllers.last, let detachedWindow = detached.window else {
            preconditionFailure("Detached window missing")
        }
        precondition(detached.panes.first === pane && pane.window !== window, "Live pane must move to new window")
        alive()
        snapshot(to: dir, step: 101)

        // Drag the only pane back into the original window at the first insertion slot.
        window.orderFront(nil)
        let singleGrab = header.convert(CGPoint(x: 60, y: 10), to: nil)
        let targetScreen = window.convertPoint(toScreen: source.grid.convert(
            CGPoint(x: source.grid.bounds.minX + 80, y: source.grid.bounds.midY), to: nil))
        let join = detachedWindow.convertPoint(fromScreen: targetScreen)
        send(.leftMouseDown, singleGrab, in: detachedWindow)
        send(.leftMouseDragged, join, in: detachedWindow)
        precondition(source.grid.insertionIndex == 0, "Target must show first insertion slot")
        precondition(detachedWindow.alphaValue == 0, "Single-pane source must not leave an empty duplicate")
        await pause()
        snapshot(to: dir, step: 102)
        send(.leftMouseUp, join, in: detachedWindow)
        await pause()
        precondition(windowControllers.count == 1 && source.panes.count == 2, "Single pane must reattach and close empty window")
        precondition(source.panes[0] === pane && source.grid.insertionIndex == nil, "Drop must honor insertion order and clear preview")
        alive()

        func stackBelow(_ dragged: PaneView, _ target: PaneView, columns: [Int]) {
            let panes = source.panes
            let pids = panes.map { $0.terminal.process.shellPid }
            let start = dragged.header.convert(CGPoint(x: 60, y: 10), to: nil)
            let frame = target.frame
            // A point in the lower half, above the old bottom-quarter drop zone.
            let drop = source.grid.convert(CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.4), to: nil)
            send(.leftMouseDown, start, in: window)
            send(.leftMouseDragged, drop, in: window)
            precondition(target.frame.height < frame.height, "Drag preview must make room below its target")
            send(.leftMouseUp, drop, in: window)
            precondition(source.grid.columnCounts == columns && windowControllers.count == 1,
                         "Dropping on the lower half must stack panes in the same window")
            precondition(dragged.frame.minX == target.frame.minX && dragged.frame.width == target.frame.width
                         && dragged.frame.maxY < target.frame.minY, "Dragged pane must sit directly below its target")
            precondition(panes.map { $0.terminal.process.shellPid } == pids
                         && panes.allSatisfy { $0.terminal.process.running }, "Stacking must preserve every shell")
        }

        stackBelow(other, pane, columns: [2])
        source.grid.restoreColumns([1, 1])
        source.addPane(assistant: settings.assistant)
        await pause()
        let right = source.panes[2]
        stackBelow(right, other, columns: [1, 2])
        precondition(pane.frame.height > other.frame.height && pane.frame.maxX < other.frame.minX,
                     "Left pane must stay full height beside the right stack")
        source.grid.restoreColumns([1, 1, 1])
        stackBelow(right, pane, columns: [2, 1])
        precondition(other.frame.height > pane.frame.height && pane.frame.maxX < other.frame.minX,
                     "Right pane must stay full height beside the left stack")
        stackBelow(right, other, columns: [1, 2])
        source.close(right)
        report(dir, "PASS: lower-half drops stack two panes, or stack on either side with three panes")

        // Three-pane geometry: crossing content and returning onto a lower header reorders.
        source.addPane(assistant: settings.assistant)
        source.grid.restoreColumns([2, 1])  // Explicit custom stack, independent of the default layout.
        await pause()
        let third = source.panes[2]
        let threeGrab = headerPoint()
        let lowerHeader = other.header.convert(CGPoint(x: 60, y: 10), to: nil)
        send(.leftMouseDown, threeGrab, in: window)
        send(.leftMouseDragged, CGPoint(x: threeGrab.x, y: threeGrab.y - 80), in: window)
        send(.leftMouseDragged, lowerHeader, in: window)
        send(.leftMouseUp, lowerHeader, in: window)
        await pause()
        precondition(source.panes[1] === pane, "Three-pane header drag must reorder into lower row")

        // The reported three-pane case: crossing onto right-hand content swaps live
        // neighbors during the drag, without detaching or waiting for mouse up.
        let thirdPID = third.terminal.process.shellPid
        let rightFrame = third.frame
        let middle = source.grid.convert(CGPoint(x: rightFrame.midX, y: rightFrame.midY), to: nil)
        send(.leftMouseDown, headerPoint(), in: window)
        send(.leftMouseDragged, middle, in: window)
        await pause()
        precondition(third.frame.midX < rightFrame.minX && windowControllers.count == 1,
                     "Body hover must preview right pane moving left")
        let stableFrame = third.frame
        for _ in 0..<20 { send(.leftMouseDragged, middle, in: window) }
        await pause()
        precondition(third.frame == stableFrame, "Stationary target must not oscillate during animation")
        snapshot(to: dir, step: 104)
        send(.leftMouseUp, middle, in: window)
        precondition(source.panes[2] === pane && source.panes[1] === third, "Center drop must swap immediately")
        // Begin the next drag immediately, before an animation completion could run.
        let back = third.header.convert(CGPoint(x: 60, y: 10), to: nil)
        send(.leftMouseDown, headerPoint(), in: window)
        send(.leftMouseDragged, back, in: window)
        send(.leftMouseUp, back, in: window)
        precondition(source.panes[1] === pane, "Consecutive drags must not be blocked by settling")
        alive()

        // Bottom of the right pane changes [2,1] to [1,2].
        let bottom = source.grid.convert(CGPoint(x: third.frame.midX, y: third.frame.minY + 30), to: nil)
        send(.leftMouseDown, headerPoint(), in: window)
        send(.leftMouseDragged, bottom, in: window)
        await pause()
        precondition(other.frame.height > third.frame.height * 1.5 && third.frame.midY > rightFrame.midY,
                     "Bottom hover must preview a full-height left pane and top-right target")
        snapshot(to: dir, step: 105)
        send(.leftMouseUp, bottom, in: window)
        precondition(source.grid.columnCounts == [1, 2] && source.panes[2] === pane,
                     "Bottom drop must split the right column")
        alive()

        // Split back to the left, then above the right pane.
        let leftBottom = source.grid.convert(CGPoint(x: other.frame.midX, y: other.frame.minY + 30), to: nil)
        send(.leftMouseDown, headerPoint(), in: window)
        send(.leftMouseDragged, leftBottom, in: window)
        send(.leftMouseUp, leftBottom, in: window)
        precondition(source.grid.columnCounts == [2, 1], "Reverse split must restore the left stack")
        let top = source.grid.convert(CGPoint(x: third.frame.midX, y: third.frame.maxY - Theme.headerHeight - 20), to: nil)
        send(.leftMouseDown, headerPoint(), in: window)
        send(.leftMouseDragged, top, in: window)
        send(.leftMouseUp, top, in: window)
        precondition(source.grid.columnCounts == [1, 2] && source.panes[1] === pane,
                     "Top drop must stack above the right pane")
        await pause()
        let savedFrames = source.panes.map(\.frame)
        send(.leftMouseDown, headerPoint(), in: window)
        send(.leftMouseDragged, leftBottom, in: window)
        NSApp.sendEvent(escape)
        send(.leftMouseUp, leftBottom, in: window)
        await pause()
        precondition(source.grid.columnCounts == [1, 2] && source.panes.map(\.frame) == savedFrames,
                     "Escape must restore the order and split geometry")
        precondition(third.terminal.process.running && third.terminal.process.shellPid == thirdPID,
                     "Swapping and splitting must preserve the target shell")
        alive()
        source.close(third)
        await pause()

        // Centering the upper-right pane on its sibling should move the lower pane
        // beneath the middle pane and reserve the full right column for the drag.
        source.addPane(restoring: nil, assistant: settings.assistant, at: 2)
        source.addPane(restoring: nil, assistant: settings.assistant, at: 3)
        source.grid.restoreColumns([1, 1, 2])
        await pause()
        let originalOrder = source.panes
        let middlePane = originalOrder[1]
        let upperRight = originalOrder[2]
        let lowerRight = originalOrder[3]
        let originalPIDs = originalOrder.map { $0.terminal.process.shellPid }
        let startRight = upperRight.header.convert(CGPoint(x: 60, y: 10), to: nil)
        let centerRight = source.grid.convert(CGPoint(x: lowerRight.frame.midX, y: lowerRight.frame.midY), to: nil)
        send(.leftMouseDown, startRight, in: window)
        send(.leftMouseDragged, centerRight, in: window)
        await pause()
        precondition(lowerRight.frame.midX == middlePane.frame.midX && lowerRight.frame.maxY < middlePane.frame.minY,
                     "Center preview must move the lower-right pane below the middle pane")
        send(.leftMouseUp, centerRight, in: window)
        precondition(source.grid.columnCounts == [1, 2, 1]
                     && source.panes == [originalOrder[0], middlePane, lowerRight, upperRight]
                     && upperRight.frame.height == originalOrder[0].frame.height && source.focused === upperRight,
                     "Center drop must commit the preview and give the dragged pane the full column")
        precondition(originalOrder.map { $0.terminal.process.shellPid } == originalPIDs,
                     "Center drop must preserve every shell")
        report(dir, "PASS: center drop preview and release move the lower pane left and fill the right column")
        source.close(upperRight)
        source.close(lowerRight)
        await pause()

        // Overlap picks the frontmost window. Escape restores the destination's original layout.
        newWindow(nil)
        guard let front = windowControllers.last, let frontWindow = front.window else {
            preconditionFailure("Overlap target missing")
        }
        frontWindow.setFrame(window.frame, display: true)
        let overlapPoint = window.convertPoint(toScreen: CGPoint(x: 100, y: 200))
        precondition(updatePaneDrag(from: detached, at: overlapPoint) && front.grid.insertionIndex != nil
                     && source.grid.insertionIndex == nil, "Frontmost eligible window must receive insertion")
        finishPaneDrag()
        frontWindow.orderOut(nil)
        precondition(updatePaneDrag(from: detached, at: overlapPoint) && source.grid.insertionIndex != nil,
                     "Hidden window must not receive insertion")
        finishPaneDrag()
        frontWindow.orderFront(nil)
        let originalFrames = source.panes.map { $0.frame }
        let frontPane = front.panes[0]
        let frontGrab = frontPane.header.convert(CGPoint(x: 60, y: 10), to: nil)
        window.orderFront(nil)
        let hover = frontWindow.convertPoint(fromScreen: overlapPoint)
        send(.leftMouseDown, frontGrab, in: frontWindow)
        send(.leftMouseDragged, hover, in: frontWindow)
        precondition(source.grid.insertionIndex != nil, "Hover must open an insertion slot")
        NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: frontWindow.windowNumber, context: nil, characters: "\u{1b}",
                                        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        send(.leftMouseUp, hover, in: frontWindow)
        await pause()
        precondition(source.grid.insertionIndex == nil && source.panes.map { $0.frame } == originalFrames,
                     "Escape must restore target layout")
        precondition(frontWindow.alphaValue == 1, "Escape must restore single-pane source window")
        // The source may cover its destination before it lifts. Restoring that source before
        // choosing the drop target must not steal the drop from the window underneath.
        frontWindow.orderFront(nil)
        send(.leftMouseDown, frontGrab, in: frontWindow)
        send(.leftMouseDragged, CGPoint(x: -80, y: frontGrab.y), in: frontWindow)
        send(.leftMouseDragged, hover, in: frontWindow)
        send(.leftMouseDragged, CGPoint(x: hover.x + 2, y: hover.y), in: frontWindow)
        precondition(source.grid.insertionIndex != nil && frontWindow.alphaValue == 0,
                     "Lifting a single-pane source must expose its destination")
        send(.leftMouseUp, CGPoint(x: hover.x + 2, y: hover.y), in: frontWindow)
        await pause()
        precondition(windowControllers.count == 1 && source.panes.contains(frontPane),
                     "Hidden source must not obscure destination during drop handoff")
        source.close(frontPane)
        alive()

        // A full target rejects incoming panes.
        for _ in 0..<4 { source.addPane(assistant: settings.assistant) }
        precondition(!updatePaneDrag(from: detached, at: targetScreen), "Full target must reject incoming pane")
        finishPaneDrag()
        for extra in source.panes.filter({ $0 !== pane && $0 !== other }) { source.close(extra) }
        await pause()
        alive()
        pane.terminal.send(txt: "printf 'DRAG_SHELL_ALIVE\\n'\n")
        report(dir, "PASS: click, header routing, body swap preview, stable target, consecutive drags, left/right/top splits, Escape geometry, outside-grid detach, single-pane reattach, insertion order, stacking, hidden targets, destination cancellation, capacity, same running shell pid=\(pid)")
        snapshot(to: dir, step: 103)
    }

    /// A trackpad-style scroll up over pane `index`.
    func scrollUp(pane index: Int) {
        guard let c = windowControllers.last, c.panes.indices.contains(index) else { return }
        let t = c.panes[index].terminal
        for _ in 0..<5 {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 5, wheel2: 0, wheel3: 0),
                  let e = NSEvent(cgEvent: cg) else { continue }
            t.scrollWheel(with: e)
        }
    }

    func snapshot(to dir: String, step: Int) {
        for (w, c) in windowControllers.enumerated() {
            guard let view = c.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let summary = c.panes.map { p in
                let f = p.frame
                return "[\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))]"
            }.joined(separator: " ")
            report(dir, "snapshot step \(step) window \(w): \(c.panes.count) panes \(summary)")
            for (i, p) in c.panes.enumerated() {
                let t = p.getTerminalSize()
                report(dir, "  pane \(i) closeAs=[Close \(c.closeName(for: p))?] cursor=\(p.terminal.getTerminal().options.cursorStyle) focused=\(c.focused === p) scrollbar=\(p.terminal.subviews.contains { $0 is NSScroller && !$0.isHidden }) width=\(Int(p.terminal.frame.width)) used=\(Int(p.terminal.getOptimalFrameSize().width)) top=[\(p.topLine())] title=[\(p.headerTitle)] running=\(p.terminal.process.running) working=\(p.isWorking) busy=\(p.isBusy) risk=\(p.closeRisk) size=\(t.cols)x\(t.rows) lines=\(t.lines): \(p.visibleText().suffix(Int(DebugHooks.env["NEXUS_LINES"] ?? "2") ?? 2))")
            }
            // The terminal leaves its default background transparent (the layer shows black
            // behind it on screen), so lay the picture over black as the window looks.
            guard let image = rep.cgImage, let ctx = CGContext(data: nil, width: image.width, height: image.height,
                                                               bitsPerComponent: 8, bytesPerRow: 0,
                                                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            ctx.setFillColor(Theme.background.cgColor)
            ctx.fill(all)
            ctx.draw(image, in: all)
            // Drawn as part of the window the terminal text comes out flipped, so paint each
            // terminal from its own capture on top.
            let scale = CGFloat(image.width) / view.bounds.width
            for p in c.panes where p.alphaValue > 0 && !p.isHiddenOrHasHiddenAncestor {
                let t = p.terminal
                guard let tr = t.bitmapImageRepForCachingDisplay(in: t.bounds) else { continue }
                t.cacheDisplay(in: t.bounds, to: tr)
                guard let timg = tr.cgImage else { continue }
                let f = t.convert(t.bounds, to: view)  // content view is not flipped: origin bottom-left
                let r = CGRect(x: f.minX * scale, y: f.minY * scale, width: f.width * scale, height: f.height * scale)
                ctx.setFillColor(Theme.background.cgColor)
                ctx.fill(r)
                ctx.draw(timg, in: r)
            }
            if let out = ctx.makeImage() {
                try? NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: "\(dir)/\(step)-\(w).png"))
            }
        }
    }
}
