import AppKit

final class ActivityDot: NSView {
    private static let animationKey = "activity"
    private var isWorking = false
    var idleColor = Theme.dotIdle { didSet { updateColor() } }

    init(diameter: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        wantsLayer = true
        layer?.cornerRadius = diameter / 2
        updateColor()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(isWorking: Bool) {
        guard let layer else { return }
        if self.isWorking != isWorking {
            self.isWorking = isWorking
            updateColor()
        }

        let key = Self.animationKey
        if !isWorking || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            layer.removeAnimation(forKey: key)
        } else if layer.animation(forKey: key) == nil {
            let blink = CABasicAnimation(keyPath: "opacity")
            blink.fromValue = 1
            blink.toValue = 0.25
            blink.duration = 0.55
            blink.autoreverses = true
            blink.repeatCount = .infinity
            blink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(blink, forKey: key)
        }
    }

    private func updateColor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = (isWorking ? Theme.dotWorking : idleColor).cgColor
        CATransaction.commit()
    }
}
