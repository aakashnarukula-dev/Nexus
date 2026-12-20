import AppKit

extension NSPanel {
    /// AppKit disables Close Terminal and Quit during the modal loop.
    /// Dismiss the panel before asking Nexus to check for running commands.
    func runModalWithShortcuts(onDismiss: () -> Void = {}) {
        var quitRequested = false
        let shortcuts = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard NSApp.modalWindow === self, self.isKeyWindow,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
            else { return event }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "w": break
            case "q": quitRequested = true
            default: return event
            }
            NSApp.stopModal()
            return nil
        }
        NSApp.runModal(for: self)
        if let shortcuts { NSEvent.removeMonitor(shortcuts) }
        onDismiss()
        orderOut(nil)
        if quitRequested { NSApp.terminate(nil) }
    }
}
