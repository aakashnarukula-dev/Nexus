import AppKit
import NexusCore

@MainActor
final class SettingsWindow: NSWindow {
    private let assistant = NSPopUpButton()
    private let ask = NSButton(checkboxWithTitle: "Ask when opening a terminal", target: nil, action: nil)
    private let save: (Assistant, Bool) -> Void

    init(save: @escaping (Assistant, Bool) -> Void) {
        self.save = save
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Nexus Settings"
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = Theme.hex(0x141414)
        isReleasedWhenClosed = false

        assistant.addItems(withTitles: Assistant.allCases.map(\.title))
        assistant.setAccessibilityLabel("Default assistant")
        for control: NSControl in [assistant, ask] {
            control.target = self
            control.action = #selector(changeAssistant)
        }
        let permissions = NSButton(title: "Permissions…", target: self, action: #selector(openPermissions))
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Default assistant"), assistant],
            [NSGridCell.emptyContentView, ask],
            [NSTextField(labelWithString: "Privacy & Security"), permissions]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 12
        grid.columnSpacing = 16
        grid.translatesAutoresizingMaskIntoConstraints = false
        guard let contentView else { return }
        contentView.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            grid.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
        setContentSize(NSSize(width: grid.fittingSize.width + 56, height: grid.fittingSize.height + 48))
        center()
    }

    func update(_ settings: Settings) {
        assistant.selectItem(withTitle: settings.assistant.title)
        ask.state = settings.askForAssistant ? .on : .off
    }

    @objc private func changeAssistant() {
        save(Assistant.allCases[assistant.indexOfSelectedItem], ask.state == .on)
    }

    @objc private func openPermissions() { PermissionsDialog.show() }
}
