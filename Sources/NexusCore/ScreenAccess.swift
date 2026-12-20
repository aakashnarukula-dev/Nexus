import Foundation

package enum ScreenAccess {
    package static let argument = "--nexus-check-screen-access"

    /// The original process can keep returning its launch-time answer after
    /// the user changes Screen Recording in Settings. Query in a short-lived
    /// copy of the same executable, just like a new tool running in a pane.
    /// Only the permissions guide calls this, on its background polling queue.
    package static func granted(executable: URL? = Bundle.main.executableURL) -> Bool {
        guard let executable else { return false }
        let check = Process()
        check.executableURL = executable
        check.arguments = [argument]
        check.standardInput = FileHandle.nullDevice
        check.standardOutput = FileHandle.nullDevice
        check.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        check.terminationHandler = { _ in finished.signal() }
        do { try check.run() } catch { return false }
        // A stalled probe must not block updates for the other permissions.
        guard finished.wait(timeout: .now() + 2) == .success else {
            if check.isRunning { check.terminate() }
            return false
        }
        return check.terminationReason == .exit && check.terminationStatus == 0
    }
}
