import AppKit
import NexusCore

/// A compact launcher using the model catalog already downloaded by Codex.
@MainActor
final class CodexLaunchDialog: NSObject {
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
    private let actionPopup = NSPopUpButton()
    private let fast = NSButton(checkboxWithTitle: "Fast mode", target: nil, action: nil)

    private init(models: [Model]) { self.models = models }

    static func choose() -> Selection? {
        let root = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let data = try? Data(contentsOf: root.appendingPathComponent("models_cache.json"))
        let catalog = data.flatMap { try? JSONDecoder().decode(Catalog.self, from: $0) }
        let models = (catalog?.models ?? []).filter { $0.visibility == "list" && !$0.slug.isEmpty && !$0.supported_reasoning_levels.isEmpty }
        let fallback = Model(slug: "gpt-6.2-sol", display_name: "GPT-6.2 Sol", visibility: "list",
                             supported_reasoning_levels: ["low", "medium", "high", "xhigh"].map { Model.Level(effort: $0) }, default_reasoning_level: "high")
        let dialog = CodexLaunchDialog(models: models.isEmpty ? [fallback] : models)
        return withExtendedLifetime(dialog) { dialog.run() }
    }

    @objc private func modelChanged() {
        let selected = models[modelPopup.indexOfSelectedItem]
        let previous = effortPopup.selectedItem?.representedObject as? String
        effortPopup.removeAllItems()
        for level in selected.supported_reasoning_levels {
            effortPopup.addItem(withTitle: level.effort == "xhigh" ? "Extra high" : level.effort.capitalized)
            effortPopup.lastItem?.representedObject = level.effort
        }
        let preferred = previous ?? (selected.supported_reasoning_levels.contains { $0.effort == "high" } ? "high" : selected.default_reasoning_level)
        if let i = effortPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == preferred }) { effortPopup.selectItem(at: i) }
    }

    private func run() -> Selection? {
        modelPopup.addItems(withTitles: models.map(\.display_name))
        if let i = models.firstIndex(where: { $0.slug == "gpt-6.2-sol" }) { modelPopup.selectItem(at: i) }
        modelPopup.target = self
        modelPopup.action = #selector(modelChanged)
        modelChanged()
        actionPopup.addItems(withTitles: ["Resume conversation", "New conversation"])
        fast.state = .on
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        func row(_ title: String, _ control: NSView) {
            let label = NSTextField(labelWithString: title)
            label.widthAnchor.constraint(equalToConstant: 65).isActive = true
            control.widthAnchor.constraint(equalToConstant: 225).isActive = true
            let row = NSStackView(views: [label, control])
            row.alignment = .centerY
            row.spacing = 8
            stack.addArrangedSubview(row)
        }
        row("Action", actionPopup)
        row("Model", modelPopup)
        row("Effort", effortPopup)
        stack.addArrangedSubview(fast)
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        let alert = NSAlert()
        alert.window.appearance = NSAppearance(named: .darkAqua)
        alert.messageText = "Open Codex"
        alert.informativeText = "Choose how to start this terminal."
        alert.accessoryView = stack
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn,
              let effort = effortPopup.selectedItem?.representedObject as? String else { return nil }
        return Selection(model: models[modelPopup.indexOfSelectedItem].slug, effort: effort,
                         fast: fast.state == .on, resume: actionPopup.indexOfSelectedItem == 0)
    }
}
