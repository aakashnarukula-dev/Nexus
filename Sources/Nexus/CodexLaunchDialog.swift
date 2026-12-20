import AppKit
import NexusCore

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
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
        titleLabel.frame = NSRect(x: 14, y: 18, width: frame.width - 28, height: 20)
        subtitleLabel.stringValue = subtitle
        subtitleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.frame = NSRect(x: 14, y: 43, width: frame.width - 28, height: 16)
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
        let resume: Bool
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
    private let actionControl = NSSegmentedControl(labels: ["Resume", "New conversation"], trackingMode: .selectOne, target: nil, action: nil)
    private let fast = NSSwitch()
    private var presetButtons: [PresetButton] = []
    private var presetSlugs: [String?] = []
    private var panel: NSPanel?
    private var accepted = false

    private init(models: [Model]) { self.models = models }

    static func choose() -> Selection? {
        let root = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let data = try? Data(contentsOf: root.appendingPathComponent("models_cache.json"))
        let catalog = data.flatMap { try? JSONDecoder().decode(Catalog.self, from: $0) }
        let available = (catalog?.models ?? []).filter { $0.visibility == "list" && !$0.slug.isEmpty && !$0.supported_reasoning_levels.isEmpty }
        let levels = ["low", "medium", "high", "xhigh"].map { Model.Level(effort: $0) }
        let fallback = [("gpt-6-luna", "GPT-6 Luna"), ("gpt-6.1-terra", "GPT-6.1 Terra"), ("gpt-6.2-sol", "GPT-6.2 Sol")].map {
            Model(slug: $0.0, display_name: $0.1, visibility: "list", supported_reasoning_levels: levels, default_reasoning_level: "high")
        }
        let dialog = CodexLaunchDialog(models: available.isEmpty ? fallback : available)
        return withExtendedLifetime(dialog) { dialog.run() }
    }

    @objc private func modelChanged() {
        guard models.indices.contains(modelPopup.indexOfSelectedItem) else { return }
        let selected = models[modelPopup.indexOfSelectedItem]
        let previous = effortPopup.selectedItem?.representedObject as? String
        effortPopup.removeAllItems()
        for level in selected.supported_reasoning_levels {
            effortPopup.addItem(withTitle: level.effort == "xhigh" ? "Extra high" : level.effort.capitalized)
            effortPopup.lastItem?.representedObject = level.effort
        }
        let preferred = previous ?? (selected.supported_reasoning_levels.contains { $0.effort == "high" } ? "high" : selected.default_reasoning_level)
        if let i = effortPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == preferred }) { effortPopup.selectItem(at: i) }
        for (index, button) in presetButtons.enumerated() { button.chosen = presetSlugs[index] == selected.slug }
    }

    @objc private func selectPreset(_ sender: NSButton) {
        guard presetSlugs.indices.contains(sender.tag), let slug = presetSlugs[sender.tag],
              let index = models.firstIndex(where: { $0.slug == slug }) else { return }
        modelPopup.selectItem(at: index)
        modelChanged()
        if let high = effortPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == "high" }) {
            effortPopup.selectItem(at: high)
        }
    }

    @objc private func openSession() { accepted = true; NSApp.stopModal() }
    @objc private func cancel() { NSApp.stopModal() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { cancel(); return false }

    private func run() -> Selection? {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        self.panel = panel
        panel.delegate = self
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = NSColor(white: 0.075, alpha: 1)
        panel.appearance = NSAppearance(named: .darkAqua)
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: 600, height: 480))
        panel.contentView = content
        func label(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular, color: CGFloat = 0.94) {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = NSColor(white: color, alpha: 1)
            field.frame = NSRect(x: x, y: y, width: width, height: size + 8)
            content.addSubview(field)
        }
        label("NEXUS  /  CODEX", x: 28, y: 31, width: 500, size: 10, weight: .bold, color: 0.56)
        label("Set up your session", x: 28, y: 54, width: 540, size: 25, weight: .semibold)
        label("Choose a starting point, then make it yours.", x: 28, y: 90, width: 540, size: 13, color: 0.62)
        label("START WITH", x: 28, y: 128, width: 300, size: 10, weight: .bold, color: 0.56)

        presetSlugs = CodexPresets.resolve(models.map(\.slug))
        for (index, title) in ["Simple", "Medium", "Complex"].enumerated() {
            let subtitle = presetSlugs[index].flatMap { slug in models.first { $0.slug == slug }?.display_name } ?? "Unavailable"
            let button = PresetButton(title: title, subtitle: subtitle, frame: NSRect(x: 28 + CGFloat(index) * 183, y: 150, width: 178, height: 77))
            button.tag = index
            button.isEnabled = presetSlugs[index] != nil
            button.target = self
            button.action = #selector(selectPreset(_:))
            content.addSubview(button)
            presetButtons.append(button)
        }
        label("SESSION", x: 28, y: 247, width: 150, size: 10, weight: .bold, color: 0.56)
        label("MODEL", x: 310, y: 247, width: 150, size: 10, weight: .bold, color: 0.56)
        actionControl.frame = NSRect(x: 28, y: 267, width: 260, height: 30)
        actionControl.selectedSegment = 0
        content.addSubview(actionControl)
        modelPopup.frame = NSRect(x: 310, y: 267, width: 260, height: 30)
        modelPopup.addItems(withTitles: models.map(\.display_name))
        modelPopup.target = self
        modelPopup.action = #selector(modelChanged)
        if let slug = presetSlugs[2], let i = models.firstIndex(where: { $0.slug == slug }) { modelPopup.selectItem(at: i) }
        content.addSubview(modelPopup)
        label("REASONING EFFORT", x: 28, y: 317, width: 200, size: 10, weight: .bold, color: 0.56)
        label("FAST MODE", x: 310, y: 317, width: 150, size: 10, weight: .bold, color: 0.56)
        effortPopup.frame = NSRect(x: 28, y: 337, width: 260, height: 30)
        content.addSubview(effortPopup)
        fast.frame = NSRect(x: 310, y: 338, width: 50, height: 26)
        fast.state = .on
        content.addSubview(fast)
        label("Faster responses", x: 373, y: 341, width: 185, size: 12, color: 0.70)
        modelChanged()
        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancelButton.bezelStyle = .rounded
        cancelButton.frame = NSRect(x: 361, y: 415, width: 85, height: 32)
        cancelButton.keyEquivalent = "\u{1b}"
        content.addSubview(cancelButton)
        let openButton = NSButton(title: "Open session", target: self, action: #selector(openSession))
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"
        openButton.frame = NSRect(x: 449, y: 415, width: 123, height: 32)
        content.addSubview(openButton)
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        guard accepted, models.indices.contains(modelPopup.indexOfSelectedItem),
              let effort = effortPopup.selectedItem?.representedObject as? String else { return nil }
        return Selection(model: models[modelPopup.indexOfSelectedItem].slug, effort: effort,
                         fast: fast.state == .on, resume: actionControl.selectedSegment == 0)
    }
}
