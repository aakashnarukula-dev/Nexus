import Foundation
import Testing
@testable import NexusCore

struct ScreenAccessTests {
    @Test func guideSeesPermissionChangesWhileTheParentStaysOpen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let probe = folder.appendingPathComponent("check")
        let permission = folder.appendingPathComponent("granted")
        let script = """
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "--nexus-check-screen-access" ] && [ -f "${0%/*}/granted" ]
        """
        try script.write(to: probe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: probe.path)
        var status = PermissionStatus()
        status.screen = ScreenAccess.granted(executable: probe)
        #expect(!status.granted(.screen))
        try Data().write(to: permission)
        status.screen = ScreenAccess.granted(executable: probe)
        #expect(status.granted(.screen))
        #expect(status.allows(.screen))
        try FileManager.default.removeItem(at: permission)
        status.screen = ScreenAccess.granted(executable: probe)
        #expect(!status.granted(.screen))
    }

    @Test func failedLaunchNeverMarksScreenGranted() {
        #expect(!ScreenAccess.granted(executable: nil))
        #expect(!ScreenAccess.granted(executable: URL(fileURLWithPath: "/dev/null")))
    }
}
