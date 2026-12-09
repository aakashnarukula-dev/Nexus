import AppKit
import OnyxCore

class TitleBarButton: NSButton {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class TabSelectButton: TitleBarButton {
    var onDrag: ((TerminalTab.DragPhase, NSEvent) -> Void)?
    private var pressEvent: NSEvent?
    private var dragging = false

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        pressEvent = event
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressEvent else { return }
        let pressLocation = pressEvent.locationInWindow
        let point = event.locationInWindow
        if !dragging {
            guard hypot(point.x - pressLocation.x, point.y - pressLocation.y) > 4 else { return }
            dragging = true
            onDrag?(.began, pressEvent)
        }
        onDrag?(.moved, event)
    }

    override func mouseUp(with event: NSEvent) {
        guard pressEvent != nil else { return }
        pressEvent = nil
        if dragging {
            dragging = false
            onDrag?(.ended, event)
        } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
            sendAction(action, to: target)
        }
    }
}

final class TerminalTab: NSView {
    enum DragPhase { case began, moved, ended }

    private static let slideAnimationKey = "tabSlide"
    let pane: PaneView
    private let selectButton = TabSelectButton()
    private let closeButton = HoverButton(title: "×")
    private let pinIcon = NSImageView()
    private let dot = CALayer()
    private var title = ""
    private var selected = false
    private var working = false

    var onSelect: ((PaneView) -> Void)?
    var onClose: ((PaneView) -> Void)?
    var onTogglePin: ((PaneView) -> Void)?
    var onDrag: ((TerminalTab, DragPhase, NSEvent) -> Void)?

    init(pane: PaneView) {
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        layer?.addSublayer(dot)
        dot.cornerRadius = 2.5
        dot.backgroundColor = Theme.dotIdle.cgColor

        selectButton.isBordered = false
        selectButton.alignment = .left
        selectButton.setAccessibilityRole(.radioButton)
        selectButton.target = self
        selectButton.action = #selector(selectTapped)
        selectButton.onDrag = { [weak self] phase, event in
            guard let self else { return }
            self.onDrag?(self, phase, event)
        }
        if pane.isPinned {
            pinIcon.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))
            pinIcon.setAccessibilityElement(false)
            addSubview(pinIcon)
        }
        addSubview(selectButton)

        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        addSubview(closeButton)

        let tabMenu = NSMenu()
        let item = tabMenu.addItem(withTitle: pane.isPinned ? "Unpin Tab" : "Pin Tab",
                                   action: #selector(pinTapped), keyEquivalent: "")
        item.target = self
        menu = tabMenu
        selectButton.menu = tabMenu
        closeButton.menu = tabMenu
        update(selected: false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    var presentedFrame: CGRect {
        guard let layer, layer.animation(forKey: Self.slideAnimationKey) != nil,
              let presentation = layer.presentation() else { return frame }
        return frame.offsetBy(dx: presentation.frame.minX - layer.frame.minX, dy: 0)
    }

    func place(in newFrame: CGRect, animated: Bool) {
        let key = Self.slideAnimationKey
        if !animated { layer?.removeAnimation(forKey: key) }
        guard frame != newFrame else { return }
        let previousX = presentedFrame.minX
        frame = newFrame
        // Keep hit testing and layout in the destination frame while Core Animation
        // carries the pixels from their current position, including on a quick reversal.
        if animated, abs(previousX - newFrame.minX) > 0.5 {
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = previousX - newFrame.minX
            slide.toValue = 0
            slide.duration = 0.18
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer?.add(slide, forKey: key)
        } else {
            layer?.removeAnimation(forKey: key)
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        dot.frame = CGRect(x: 10, y: (h - 5) / 2, width: 5, height: 5)
        pinIcon.frame = CGRect(x: 19, y: (h - 11) / 2, width: 11, height: 11)
        closeButton.frame = CGRect(x: bounds.width - 24, y: (h - 18) / 2, width: 18, height: 18)
        selectButton.frame = CGRect(x: 0, y: 0, width: closeButton.frame.minX, height: h)
    }

    func update(selected: Bool) {
        updateActivity()
        let name = pane.headerTitle
        guard title != name || self.selected != selected else { return }
        title = name
        self.selected = selected
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = pane.isPinned ? 34 : 22
        style.lineBreakMode = name.hasPrefix("/") || name.hasPrefix("~/") ? .byTruncatingMiddle : .byTruncatingTail
        selectButton.attributedTitle = NSAttributedString(string: PaneTitle.tabLabel(name), attributes: [
            .font: Theme.ui(11.5, selected ? .semibold : .medium),
            .foregroundColor: selected ? Theme.headerTextFocused : Theme.headerText,
            .paragraphStyle: style,
        ])
        pinIcon.contentTintColor = selected ? Theme.headerTextFocused : Theme.headerText
        selectButton.toolTip = name
        selectButton.setAccessibilityLabel(pane.isPinned ? "\(name), pinned" : name)
        selectButton.setAccessibilityValue(selected ? 1 : 0)
        closeButton.toolTip = "Close \(name)"
        closeButton.setAccessibilityLabel("Close \(name)")
        layer?.backgroundColor = (selected ? Theme.tabSelected : Theme.divider).cgColor
    }

    func updateActivity() {
        let isWorking = pane.isWorking
        if working != isWorking {
            working = isWorking
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            dot.backgroundColor = (isWorking ? Theme.dotWorking : Theme.dotIdle).cgColor
            CATransaction.commit()
        }

        let animationKey = "activity"
        if !isWorking || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            dot.removeAnimation(forKey: animationKey)
        } else if dot.animation(forKey: animationKey) == nil {
            let blink = CABasicAnimation(keyPath: "opacity")
            blink.fromValue = 1
            blink.toValue = 0.25
            blink.duration = 0.55
            blink.autoreverses = true
            blink.repeatCount = .infinity
            blink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            dot.add(blink, forKey: animationKey)
        }
    }

    @objc private func selectTapped() { onSelect?(pane) }
    @objc private func closeTapped() { onClose?(pane) }
    @objc private func pinTapped() { onTogglePin?(pane) }
}

/// A nonactivating window for the live pane while its original tab handles the mouse gesture.
final class TabDragWindow: NSPanel {
    static let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable,
                                           .fullSizeContentView, .nonactivatingPanel]

    init(pane: PaneView, size: CGSize, at point: CGPoint, grab: CGPoint) {
        let frame = Self.frame(at: point, size: size, grab: grab)
        super.init(contentRect: NSWindow.contentRect(forFrameRect: frame, styleMask: Self.style),
                   styleMask: Self.style, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        title = "Onyx"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = Theme.background

        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        contentView = content
        let topBar = TopBar(frame: CGRect(x: 0, y: content.bounds.height - Theme.topBarHeight,
                                          width: content.bounds.width, height: Theme.topBarHeight))
        let tab = TerminalTab(pane: pane)
        tab.frame = CGRect(x: Theme.tabStripInset, y: 4, width: 204, height: Theme.topBarHeight - 4)
        tab.update(selected: true)
        topBar.addSubview(tab)
        pane.removeFromSuperview()
        pane.showsHeader = false
        pane.isHidden = false
        pane.frame = CGRect(x: Theme.margin, y: Theme.margin, width: content.bounds.width - Theme.margin * 2,
                            height: topBar.frame.minY - Theme.margin * 2)
        content.addSubview(pane)
        content.addSubview(topBar)
        setFrame(frame, display: false)
    }

    static func frame(at point: CGPoint, size: CGSize, grab: CGPoint) -> CGRect {
        CGRect(x: point.x - Theme.tabStripInset - min(max(grab.x, 0), 204),
               y: point.y - size.height + Theme.topBarHeight - grab.y, width: size.width, height: size.height)
    }

    func follow(_ point: CGPoint, grab: CGPoint, docking: Bool) {
        if docking {
            if isVisible { orderOut(nil) }
        } else {
            setFrameOrigin(Self.frame(at: point, size: frame.size, grab: grab).origin)
            if !isVisible { orderFrontRegardless() }
        }
    }
}
