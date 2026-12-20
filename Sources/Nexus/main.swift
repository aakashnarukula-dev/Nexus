import AppKit
import NexusCore

// Exit before creating NSApplication, a terminal, or a second Dock icon.
// Preflight only checks permission. It never prompts or starts a recording.
if CommandLine.arguments.dropFirst().elementsEqual([ScreenAccess.argument]) {
    exit(CGPreflightScreenCaptureAccess() ? EXIT_SUCCESS : EXIT_FAILURE)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
