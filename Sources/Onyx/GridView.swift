import AppKit
import OnyxCore

/// Tiles panes per `GridLayout`, lets the gaps between them be dragged, and lets a pane be moved by its header.
final class GridView: NSView {
    private(set) var panes: [PaneView] = []
    private weak var displayedTab: PaneView?
    private var widths: [CGFloat] = []
    private var heights: [[CGFloat]] = []
    private var drag: Divider?
    private var lastPoint: CGPoint = .zero

    /// A draggable gap: between columns `index` and `index + 1`, or rows within `column`.
    private enum Divider: Equatable {
        case column(index: Int)
        case row(column: Int, index: Int)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private(set) var columnCounts: [Int] = []
    private var columns: [Int] { columnCounts }

    /// Called with the new pane order after the user drags a pane to another place.
    var onReorder: (([PaneView]) -> Void)?

    func setPanes(_ new: [PaneView], columns newColumns: [Int]? = nil, animated: Bool = false) {
        clearInsertion(restoring: false)
        cancelMove()  // a pane added or closed mid-drag ends the drag
        let added = new.filter { !panes.contains($0) }
        let removed = panes.filter { !new.contains($0) }
        let counts: [Int]
        if added.isEmpty, removed.count == 1, let index = panes.firstIndex(of: removed[0]) {
            counts = columnsRemovingPane(at: index)
        } else {
            counts = newColumns ?? GridLayout.columns(for: new.count)
        }
        for p in removed { p.removeFromSuperview() }
        panes = new
        for p in added {
            addSubview(p)
            p.onHeaderDrag = { [weak self] pane, phase, event in self?.headerDrag(pane, phase, event) }
        }
        setColumns(counts)
        if animated, displayedTab == nil {
            needsLayout = false
            let frames = GridLayout.frames(columns: columns, widths: widths, heights: heights, in: area, gap: Theme.gap)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                for (pane, frame) in zip(panes, frames) {
                    pane.setFrameSize(frame.size)
                    if added.contains(pane) { pane.frame = frame }
                    else { pane.animator().setFrameOrigin(frame.origin) }
                }
            }
        } else {
            layoutSubtreeIfNeeded()
        }
    }

    /// Closing either member of a stack gives its sibling the whole column.
    private func columnsRemovingPane(at index: Int) -> [Int] {
        guard let stack = columns.indices.first(where: { columns[$0] == 2 && columnRange($0).contains(index) }) else {
            return GridLayout.columns(for: panes.count - 1)
        }
        var remaining = columns
        remaining[stack] = 1
        return remaining
    }

    private func rowHeights(for counts: [Int]) -> [[CGFloat]] {
        counts.enumerated().map { c, rows in
            counts.count == columns.count && rows == columns[c] ? heights[c] : Array(repeating: 1 / CGFloat(rows), count: rows)
        }
    }

    private func setColumns(_ counts: [Int]) {
        drag = nil  // a pane closing mid-drag must not leave a divider index into the old layout
        heights = rowHeights(for: counts)
        if counts.count != columns.count {
            widths = Array(repeating: 1 / CGFloat(max(counts.count, 1)), count: counts.count)
        }
        columnCounts = counts
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    func restoreColumns(_ saved: [Int]?) {
        guard let saved, !saved.isEmpty, saved.reduce(0, +) == panes.count,
              saved.allSatisfy({ (1...2).contains($0) }) else { return }
        setColumns(saved)
        layoutSubtreeIfNeeded()
    }

    /// Where the panes go: the view less the margin around them.
    private var area: CGRect { bounds.insetBy(dx: Theme.margin, dy: Theme.margin) }

    func showTab(_ pane: PaneView?) {
        guard displayedTab !== pane else { return }
        clearInsertion(restoring: false)
        cancelMove()
        drag = nil
        displayedTab = pane
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: self)
    }

    override func layout() {
        super.layout()
        guard move == nil, insertionPreview == nil else { return }  // drag previews place panes themselves
        if let displayedTab {
            for pane in panes {
                pane.isHidden = pane !== displayedTab
                if pane === displayedTab {
                    pane.showsHeader = false
                    pane.frame = area
                }
            }
            return
        }
        let frames = GridLayout.frames(columns: columns, widths: widths, heights: heights, in: area, gap: Theme.gap)
        for (pane, frame) in zip(panes, frames) {
            pane.showsHeader = true
            pane.frame = frame
            pane.isHidden = false
        }
    }

    // MARK: Divider dragging

    private var paneFrames: [CGRect] { panes.map(\.frame) }

    /// Panes of column `c` in pane order.
    private func columnRange(_ c: Int) -> Range<Int> {
        let start = columns.prefix(c).reduce(0, +)
        return start..<(start + columns[c])
    }

    private func divider(at p: CGPoint) -> Divider? {
        guard displayedTab == nil else { return nil }
        let slop: CGFloat = 3
        let cols = columns
        let frames = paneFrames
        for c in 0..<max(cols.count - 1, 0) {
            let x = frames[columnRange(c).lowerBound].maxX + Theme.gap / 2
            if abs(p.x - x) <= slop + Theme.gap / 2 { return .column(index: c) }
        }
        for c in 0..<cols.count where cols[c] > 1 {
            let r = columnRange(c)
            let top = frames[r.lowerBound]
            guard p.x >= top.minX, p.x <= top.maxX else { continue }
            let y = top.minY - Theme.gap / 2
            if abs(p.y - y) <= slop + Theme.gap / 2 { return .row(column: c, index: 0) }
        }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if bounds.contains(local), divider(at: local) != nil { return self }
        return super.hitTest(point)
    }

    override func resetCursorRects() {
        guard displayedTab == nil else { return }
        let cols = columns
        let frames = paneFrames
        guard frames.count == panes.count, !frames.isEmpty else { return }
        for c in 0..<max(cols.count - 1, 0) {
            let x = frames[columnRange(c).lowerBound].maxX
            addCursorRect(CGRect(x: x - 3, y: 0, width: Theme.gap + 6, height: bounds.height), cursor: .resizeLeftRight)
        }
        for c in 0..<cols.count where cols[c] > 1 {
            let top = frames[columnRange(c).lowerBound]
            addCursorRect(CGRect(x: top.minX, y: top.minY - Theme.gap - 3, width: top.width, height: Theme.gap + 6),
                          cursor: .resizeUpDown)
        }
    }

    override func mouseDown(with event: NSEvent) {
        lastPoint = convert(event.locationInWindow, from: nil)
        drag = divider(at: lastPoint)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let p = convert(event.locationInWindow, from: nil)
        switch drag {
        case .column(let i):
            guard i + 1 < widths.count else { self.drag = nil; return }
            let usable = area.width - Theme.gap * CGFloat(widths.count - 1)
            widths = GridLayout.drag(fractions: widths, divider: i, by: p.x - lastPoint.x, total: usable, min: Theme.minPane.width)
        case .row(let c, let i):
            guard c < heights.count, i + 1 < heights[c].count else { self.drag = nil; return }
            let usable = area.height - Theme.gap * CGFloat(heights[c].count - 1)
            // AppKit y grows upward; row 0 is the top pane, so dragging up shrinks it.
            heights[c] = GridLayout.drag(fractions: heights[c], divider: i, by: lastPoint.y - p.y, total: usable, min: Theme.minPane.height)
        }
        lastPoint = p
        needsLayout = true
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Moving panes

    /// A pane being dragged by its header. It follows the cursor; the others slide into the places
    /// they would take if it were dropped there, and an outline marks where it will land.
    private struct Move {
        let pane: PaneView
        let from: Int
        var plan: GridLayout.PaneDrop
        let slots: [CGRect]
        let grab: CGPoint  // cursor offset inside the dragged pane
        let placeholder: NSView
        let token: Int
        let windowAlpha: CGFloat
        var floating = false
        var dropping = false  // released; settling into place
    }

    private var move: Move?
    private var moveCount = 0
    private var preview: TerminalDragPreview?
    private var escapeMonitor: Any?

    /// The host highlights the frontmost eligible destination, even when it overlaps this window.
    var onDragLocation: ((NSPoint) -> Bool)?
    var onDragFinished: (() -> Void)?
    var onDropFrame: ((PaneView, NSPoint) -> NSRect?)?

    private func headerDrag(_ pane: PaneView, _ phase: PaneHeader.DragPhase, _ event: NSEvent) {
        guard displayedTab == nil else { return }
        // Only the pane being moved steers the move; a grab while another is settling is ignored.
        if let m = move, m.pane !== pane || m.dropping { return }
        let p = convert(event.locationInWindow, from: nil)
        switch phase {
        case .began: beginMove(pane, at: p)
        case .moved: updateMove(to: p)
        case .ended:
            updateMove(to: p)
            if let w = window, let m = move, m.floating, !m.dropping {
                let screen = w.convertPoint(toScreen: event.locationInWindow)
                move?.dropping = true
                let finish: @MainActor @Sendable () -> Void = { [weak self] in
                    guard let self, self.move?.token == m.token else { return }
                    // Keep a hidden one-pane source transparent until the host selects the
                    // destination. Restoring it first would obscure the window beneath it.
                    self.cancelMove(clearDestination: false, restoreWindow: false)
                    self.onTearOff?(m.pane, screen)
                    self.window?.alphaValue = m.windowAlpha
                }
                if let frame = onDropFrame?(m.pane, screen), let preview {
                    preview.settle(into: frame, completion: finish)
                    // Finish the move even if AppKit omits the panel animation's completion.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { finish() }
                } else { finish() }
                return
            }
            endMove()
        }
    }

    /// Released pane and screen position. The host either joins a window or creates one.
    var onTearOff: ((PaneView, NSPoint) -> Void)?

    private func beginMove(_ pane: PaneView, at p: CGPoint) {
        guard move == nil, let from = panes.firstIndex(of: pane) else { return }
        let placeholder = PassThroughView(frame: pane.frame)
        placeholder.wantsLayer = true
        placeholder.layer?.cornerRadius = Theme.cornerRadius
        placeholder.layer?.borderWidth = 1.5
        placeholder.layer?.borderColor = Theme.accent.withAlphaComponent(0.6).cgColor
        placeholder.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.05).cgColor
        addSubview(placeholder, positioned: .below, relativeTo: nil)
        // Capture once. The preview follows the pointer without resizing a live PTY
        // or taking a fresh terminal snapshot on every boundary crossing.
        if let window {
            preview = TerminalDragPreview(pane: pane, screenFrame: window.convertToScreen(convert(pane.frame, to: nil)))
        }
        pane.alphaValue = 0
        moveCount += 1
        move = Move(pane: pane, from: from,
                    plan: GridLayout.dropping(from: from, onto: from, edge: .center, columns: columns),
                    slots: panes.map(\.frame),
                    grab: CGPoint(x: p.x - pane.frame.minX, y: p.y - pane.frame.minY), placeholder: placeholder,
                    token: moveCount, windowAlpha: window?.alphaValue ?? 1)
        NSCursor.closedHand.push()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.cancelMove()
            return nil
        }
    }

    private func updateMove(to p: CGPoint) {
        guard var m = move, !m.dropping, let window else { return }
        let screen = window.convertPoint(toScreen: convert(p, to: nil))
        let joining = onDragLocation?(screen) ?? false
        // Whole source grid accepts local drops. Only leaving it tears a pane off.
        // Use the original slots for hit testing so animated neighbors cannot move
        // the target out from under a stationary pointer and cause oscillation.
        if joining || !bounds.contains(p) {
            if !m.floating {
                m.placeholder.alphaValue = 0
                // A window losing its only pane travels as the preview, without an empty duplicate.
                if panes.count == 1 { window.alphaValue = 0 }
                let others = panes.filter { $0 !== m.pane }
                let frames = frames(for: columnsRemovingPane(at: m.from))
                animate(others, into: frames)
                m.floating = true
            }
            move = m
            preview?.follow(screen, grab: m.grab, joining: joining)
            return
        }
        let returning = m.floating
        if returning {
            m.floating = false
            m.placeholder.alphaValue = 1
            window.alphaValue = m.windowAlpha
        }
        preview?.follow(screen, grab: m.grab, joining: true)
        let target = GridLayout.slot(at: p, in: m.slots) ?? m.slots.indices.min {
            hypot(m.slots[$0].midX - p.x, m.slots[$0].midY - p.y) < hypot(m.slots[$1].midX - p.x, m.slots[$1].midY - p.y)
        } ?? m.from
        let slot = m.slots[target]
        let targetIsFullHeight = columns.indices.contains { columns[$0] == 1 && columnRange($0).first == target }
        let lowerDropY = targetIsFullHeight ? slot.midY : slot.minY + slot.height * 0.25
        var edge: GridLayout.DropEdge = .center
        // In a three-column grid, a lower pane can move directly into another column's vacant lower slot.
        if targetIsFullHeight, columns.count == 3,
           columns.indices.contains(where: { columns[$0] == 2 && columnRange($0).last == m.from }) {
            edge = .below
        } else if p.y < lowerDropY { edge = .below }
        else if p.y > slot.maxY - slot.height * 0.25 && p.y < slot.maxY - Theme.headerHeight { edge = .above }
        var plan = GridLayout.dropping(from: m.from, onto: target, edge: edge, columns: columns)
        var frames = frames(for: plan.columns)
        if frames.contains(where: { $0.height < Theme.minPane.height }) {
            plan = GridLayout.dropping(from: m.from, onto: target, edge: .center, columns: columns)
            frames = self.frames(for: plan.columns)
        }
        guard plan != m.plan || returning else { move = m; return }
        m.plan = plan
        move = m
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for (i, original) in plan.order.enumerated() {
                let pane = panes[original]
                let frame = frames[i]
                if pane === m.pane { m.placeholder.animator().frame = frame; continue }
                if pane.frame.size != frame.size { pane.setFrameSize(frame.size) }
                pane.animator().setFrameOrigin(frame.origin)
            }
        }
    }

    private func frames(for counts: [Int]) -> [CGRect] {
        GridLayout.frames(columns: counts, widths: counts.count == columns.count ? widths : nil,
                          heights: rowHeights(for: counts), in: area, gap: Theme.gap)
    }

    private func endMove() {
        guard let m = move, !m.dropping else { return }
        let frames = frames(for: m.plan.columns)
        let order = m.plan.order.map { panes[$0] }
        cancelMove()
        panes = order
        setColumns(m.plan.columns)
        // Commit immediately, so the very next mouse down can start another drag.
        for (pane, frame) in zip(panes, frames) { pane.frame = frame }
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: self)
        onReorder?(order)
        m.pane.focus()
    }

    /// Ends a drag: the dragged pane's lift goes away and the grid lays out its current order.
    private func cancelMove(clearDestination: Bool = true, restoreWindow: Bool = true) {
        guard let m = move else { return }
        move = nil
        preview?.close()
        preview = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        if clearDestination { onDragFinished?() }
        m.placeholder.removeFromSuperview()
        m.pane.layer?.shadowOpacity = 0
        m.pane.alphaValue = 1
        if restoreWindow { window?.alphaValue = m.windowAlpha }
        NSCursor.pop()
        needsLayout = true
    }

    private var insertionPreview: NSView?
    private(set) var insertionIndex: Int?

    private func animate(_ views: [PaneView], into frames: [CGRect]) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for (pane, frame) in zip(views, frames) {
                pane.setFrameSize(frame.size)
                pane.animator().setFrameOrigin(frame.origin)
            }
        }
    }

    /// Slides neighboring panes aside to open the incoming pane's slot.
    func showInsertion(at point: CGPoint) -> CGRect {
        let slots = displayedTab == nil ? frames(for: GridLayout.columns(for: panes.count + 1)) : []
        let index = slots.isEmpty ? panes.count : GridLayout.slot(at: point, in: slots) ?? slots.indices.min {
            hypot(slots[$0].midX - point.x, slots[$0].midY - point.y) < hypot(slots[$1].midX - point.x, slots[$1].midY - point.y)
        } ?? 0
        let frame = slots.isEmpty ? area : slots[index]
        guard insertionIndex != index || insertionPreview?.frame != frame else { return frame }
        if insertionPreview == nil {
            let view = PassThroughView(frame: frame)
            view.wantsLayer = true
            view.layer?.cornerRadius = Theme.cornerRadius
            view.layer?.borderWidth = 2
            view.layer?.borderColor = Theme.accent.cgColor
            view.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.15).cgColor
            addSubview(view, positioned: .above, relativeTo: nil)
            insertionPreview = view
            view.alphaValue = 0
        }
        insertionIndex = index
        if displayedTab == nil {
            animate(panes, into: slots.enumerated().filter { $0.offset != index }.map(\.element))
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            insertionPreview?.animator().frame = frame
            insertionPreview?.animator().alphaValue = 1
        }
        return frame
    }

    func clearInsertion(restoring: Bool = true) {
        guard insertionPreview != nil else { return }
        insertionPreview?.removeFromSuperview()
        insertionPreview = nil
        insertionIndex = nil
        if restoring, displayedTab == nil {
            let frames = GridLayout.frames(columns: columns, widths: widths, heights: heights, in: area, gap: Theme.gap)
            animate(panes, into: frames)
        }
    }

    /// The pane next to `pane` in a direction, by nearest frame centre.
    func neighbour(of pane: PaneView, dx: CGFloat, dy: CGFloat) -> PaneView? {
        let c = CGPoint(x: pane.frame.midX, y: pane.frame.midY)
        return panes.filter { $0 !== pane }.filter {
            let d = CGPoint(x: $0.frame.midX - c.x, y: $0.frame.midY - c.y)
            return dx != 0 ? d.x * dx > 1 : d.y * dy > 1
        }.min { a, b in
            hypot(a.frame.midX - c.x, a.frame.midY - c.y) < hypot(b.frame.midX - c.x, b.frame.midY - c.y)
        }
    }
}

/// Shows content but never takes the mouse.
private final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A window-level drag image that follows the pointer without moving the live terminal view.
final class TerminalDragPreview: NSPanel {
    private let scale: CGFloat
    private var joining = false

    convenience init(pane: PaneView, screenFrame: NSRect) {
        self.init(image: Self.snapshot(pane), screenFrame: screenFrame)
    }

    convenience init(tab: TerminalTab, screenFrame: NSRect) {
        let image = NSImage(size: tab.bounds.size)
        if let snapshot = tab.bitmapImageRepForCachingDisplay(in: tab.bounds) {
            tab.cacheDisplay(in: tab.bounds, to: snapshot)
            image.addRepresentation(snapshot)
        }
        self.init(image: image, screenFrame: screenFrame)
    }

    private init(image snapshot: NSImage?, screenFrame: NSRect) {
        scale = min(1, 720 / screenFrame.width, 480 / screenFrame.height)
        super.init(contentRect: screenFrame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        let image = NSImageView(frame: NSRect(origin: .zero, size: screenFrame.size))
        image.image = snapshot
        image.imageScaling = .scaleAxesIndependently
        image.wantsLayer = true
        image.layer?.backgroundColor = Theme.background.cgColor
        image.layer?.cornerRadius = Theme.cornerRadius
        image.layer?.masksToBounds = true
        contentView = image
        setContentSize(CGSize(width: screenFrame.width * scale, height: screenFrame.height * scale))
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = 0.94
        }
    }

    func follow(_ point: NSPoint, grab: CGPoint, joining: Bool) {
        setFrameOrigin(CGPoint(x: point.x - grab.x * scale, y: point.y - grab.y * scale))
        if joining != self.joining {
            self.joining = joining
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                animator().alphaValue = joining ? 0.75 : 0.94
            }
        }
    }

    func settle(into frame: NSRect, completion: @escaping @MainActor @Sendable () -> Void) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(frame, display: true)
            animator().alphaValue = 1
        }, completionHandler: {
            MainActor.assumeIsolated { completion() }
        })
    }

    private static func snapshot(_ pane: PaneView) -> NSImage? {
        guard let rep = pane.bitmapImageRepForCachingDisplay(in: pane.bounds) else { return nil }
        pane.cacheDisplay(in: pane.bounds, to: rep)
        guard let base = rep.cgImage,
              let context = CGContext(data: nil, width: base.width, height: base.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        context.setFillColor(Theme.background.cgColor)
        context.fill(rect)
        context.draw(base, in: rect)
        // SwiftTerm's own capture keeps terminal text upright, unlike the parent capture.
        let terminal = pane.terminal
        if let text = terminal.bitmapImageRepForCachingDisplay(in: terminal.bounds) {
            terminal.cacheDisplay(in: terminal.bounds, to: text)
            if let image = text.cgImage {
                let scale = CGFloat(base.width) / pane.bounds.width
                let frame = terminal.convert(terminal.bounds, to: pane)
                let target = CGRect(x: frame.minX * scale, y: (pane.bounds.height - frame.maxY) * scale,
                                    width: frame.width * scale, height: frame.height * scale)
                context.fill(target)
                context.draw(image, in: target)
            }
        }
        guard let image = context.makeImage() else { return nil }
        return NSImage(cgImage: image, size: pane.bounds.size)
    }
}
