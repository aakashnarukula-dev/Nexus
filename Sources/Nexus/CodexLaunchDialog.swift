import AppKit
import NexusCore

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class SessionActionButton: NSButton {
    private let primary: Bool

    init(title: String, target: AnyObject, action: Selector, primary: Bool) {
        self.primary = primary
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 8
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        updateBackground()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var isHighlighted: Bool { didSet { updateBackground() } }
    private func updateBackground() {
        let base = primary ? NSColor.controlAccentColor : NSColor(white: 0.27, alpha: 1)
        layer?.backgroundColor = (isHighlighted ? base.withAlphaComponent(0.7) : base).cgColor
    }
}

private final class PresetButton: NSButton {
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    var chosen = false { didSet { updateAppearance() } }

    init(title: String, subtitle: String, frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        self.title = ""
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        setAccessibilityLabel("\(title), \(subtitle)")
        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.frame = NSRect(x: 12, y: 11, width: frame.width - 24, height: 20)
        subtitleLabel.stringValue = subtitle
        subtitleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.frame = NSRect(x: 12, y: 35, width: frame.width - 24, height: 16)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        updateAppearance()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var isEnabled: Bool { didSet { updateAppearance() } }
    private func updateAppearance() {
        layer?.backgroundColor = NSColor(white: chosen ? 0.20 : 0.115, alpha: 1).cgColor
        layer?.borderColor = NSColor(white: chosen ? 0.82 : 0.24, alpha: 1).cgColor
        titleLabel.textColor = NSColor(white: isEnabled ? 0.96 : 0.36, alpha: 1)
        subtitleLabel.textColor = NSColor(white: isEnabled ? 0.65 : 0.33, alpha: 1)
    }
}

/// A compact launcher using the model catalog already downloaded by Codex.
@MainActor
final class CodexLaunchDialog: NSObject, NSWindowDelegate {
    struct Selection {
        let model: String
        let effort: String
        let fast: Bool
    }
    struct Catalog: Decodable { let models: [Model] }
    struct Model: Decodable {
        struct Level: Decodable { let effort: String }
        let slug: String
        let display_name: String
        let visibility: String
        let supported_reasoning_levels: [Level]
        let default_reasoning_level: String?
    }

    private let models: [Model]
    private let modelPopup = NSPopUpButton()
    private let effortPopup = NSPopUpButton()
    private let fast = NSSwitch()
    private var presetButtons: [PresetButton] = []
    private var panel: NSPanel?
    private var accepted = false

    private init(models: [Model]) { self.models = models }

    static func choose(parent: NSWindow?) -> Selection? {
        let root = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let data = try? Data(contentsOf: root.appendingPathComponent("models_cache.json"))
        let catalog = data.flatMap { try? JSONDecoder().decode(Catalog.self, from: $0) }
        let available = (catalog?.models ?? []).filter { $0.visibility == "list" && !$0.slug.isEmpty && !$0.supported_reasoning_levels.isEmpty }
        let levels = ["low", "medium", "high", "xhigh"].map { Model.Level(effort: $0) }
        let fallback = [("gpt-6-luna", "GPT-6 Luna"), ("gpt-6.1-terra", "GPT-6.1 Terra"), ("gpt-6.2-sol", "GPT-6.2 Sol"), ("gpt-6.3-astra", "GPT-6.3 Astra")].map {
            Model(slug: $0.0, display_name: $0.1, visibility: "list", supported_reasoning_levels: levels, default_reasoning_level: "high")
        }
        let dialog = CodexLaunchDialog(models: available.isEmpty ? fallback : available)
        return withExtendedLifetime(dialog) { dialog.run(parent: parent) }
    }

    private var selectedModel: Model? {
        guard let slug = modelPopup.selectedItem?.representedObject as? String else { return nil }
        return models.first { $0.slug == slug }
    }

    @objc private func modelChanged() {
        guard let selected = selectedModel else { return }
        let previous = effortPopup.selectedItem?.representedObject as? String
        effortPopup.removeAllItems()
        for level in selected.supported_reasoning_levels {
            effortPopup.addItem(withTitle: level.effort == "xhigh" ? "Extra high" : level.effort.capitalized)
            effortPopup.lastItem?.representedObject = level.effort
        }
        let preferred = previous ?? (selected.supported_reasoning_levels.contains { $0.effort == "high" } ? "high" : selected.default_reasoning_level)
        if let i = effortPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == preferred }) { effortPopup.selectItem(at: i) }
    }

    @objc private func selectPreset(_ sender: NSButton) {
        configureModelMenu(for: CodexPreset.allCases[sender.tag])
        if let high = effortPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == "high" }) {
            effortPopup.selectItem(at: high)
        }
    }

    private func configureModelMenu(for preset: CodexPreset?) {
        let available = preset.map { preset in models.filter { preset.matches($0.slug) } } ?? models
        let defaultSlug = preset?.defaultModel(in: available.map(\.slug))
        modelPopup.removeAllItems()
        for model in available {
            let item = NSMenuItem(title: model.display_name, action: nil, keyEquivalent: "")
            item.representedObject = model.slug
            modelPopup.menu?.addItem(item)
        }
        let index = available.firstIndex { $0.slug == defaultSlug } ?? 0
        modelPopup.selectItem(at: index)
        for (mode, button) in zip(CodexPreset.allCases, presetButtons) {
            button.chosen = mode == preset
        }
        modelChanged()
    }

    @objc private func openSession() { accepted = true; NSApp.stopModal() }
    @objc private func cancel() { NSApp.stopModal() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { cancel(); return false }

    private func run(parent: NSWindow?) -> Selection? {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 678, height: 228),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        self.panel = panel
        panel.delegate = self
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = NSColor(white: 0.075, alpha: 1)
        panel.appearance = NSAppearance(named: .darkAqua)
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: 678, height: 228))
        panel.contentView = content
        func label(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular, color: CGFloat = 0.94) {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = NSColor(white: color, alpha: 1)
            field.frame = NSRect(x: x, y: y, width: width, height: size + 8)
            content.addSubview(field)
        }

        let slugs = models.map(\.slug)
        for (index, preset) in CodexPreset.allCases.enumerated() {
            let model = preset.defaultModel(in: slugs).flatMap { slug in models.first { $0.slug == slug } }
            let button = PresetButton(title: preset.title, subtitle: model?.display_name ?? "Unavailable", frame: NSRect(x: 24 + CGFloat(index) * 158, y: 28, width: 151, height: 64))
            button.tag = index
            button.isEnabled = model != nil
            button.target = self
            button.action = #selector(selectPreset(_:))
            content.addSubview(button)
            presetButtons.append(button)
        }
        label("MODEL", x: 24, y: 104, width: 190, size: 10, weight: .bold, color: 0.56)
        modelPopup.frame = NSRect(x: 24, y: 120, width: 190, height: 27)
        modelPopup.target = self
        modelPopup.action = #selector(modelChanged)
        content.addSubview(modelPopup)
        label("REASONING EFFORT", x: 226, y: 104, width: 150, size: 10, weight: .bold, color: 0.56)
        label("FAST MODE", x: 386, y: 104, width: 110, size: 10, weight: .bold, color: 0.56)
        effortPopup.frame = NSRect(x: 226, y: 120, width: 148, height: 27)
        content.addSubview(effortPopup)
        fast.frame = NSRect(x: 386, y: 120, width: 50, height: 26)
        fast.state = .on
        content.addSubview(fast)
        let initialPreset: CodexPreset? = if CodexPreset.medium.defaultModel(in: slugs) != nil {
            .medium
        } else {
            slugs.lazy.compactMap { slug in CodexPreset.allCases.first { $0.matches(slug) } }.first
        }
        configureModelMenu(for: initialPreset)
        let cancelButton = SessionActionButton(title: "Cancel", target: self, action: #selector(cancel), primary: false)
        cancelButton.frame = NSRect(x: 24, y: 168, width: 138, height: 44)
        cancelButton.keyEquivalent = "\u{1b}"
        content.addSubview(cancelButton)
        let openButton = SessionActionButton(title: "Open session", target: self, action: #selector(openSession), primary: true)
        openButton.keyEquivalent = "\r"
        openButton.frame = NSRect(x: 170, y: 168, width: 484, height: 44)
        content.addSubview(openButton)
        // NSWindow.center() places a standalone panel above the screen's midpoint.
        let screen = parent?.screen ?? NSScreen.main ?? panel.screen
        if let frame = parent?.frame ?? screen?.frame {
            let panelSize = panel.frame.size
            var origin = NSPoint(x: frame.midX - panelSize.width / 2, y: frame.midY - panelSize.height / 2)
            if let visible = screen?.visibleFrame {
                origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - panelSize.width))
                origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - panelSize.height))
            }
            panel.setFrameOrigin(origin)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.runModalWithShortcuts()
        guard accepted, let model = selectedModel,
              let effort = effortPopup.selectedItem?.representedObject as? String else { return nil }
        return Selection(model: model.slug, effort: effort, fast: fast.state == .on)
    }
}
