import Testing
@testable import NexusCore

struct PermissionStatusTests {
    @Test func unknownAndDeniedAccessStayUnchecked() {
        var status = PermissionStatus()
        #expect(Permission.allCases.allSatisfy { !status.granted($0) })
        status.disk = nil
        status.mic = .unavailable
        #expect(Permission.allCases.allSatisfy { !status.granted($0) })
        #expect(status.scope(.disk) != nil)
    }

    @Test func scopedGrantsNameOnlyVerifiedTargets() {
        var status = PermissionStatus()
        status.folders = ["Documents"]
        status.apps = ["Safari"]
        #expect(status.granted(.files))
        #expect(status.scope(.files) == "Verified for Documents")
        #expect(status.granted(.automation))
        #expect(status.scope(.automation) == "Verified for Safari")
        #expect(!status.granted(.control))
        #expect(!status.granted(.disk))
        status.apps = []
        status.folders = []
        #expect(!status.granted(.automation))
        #expect(!status.granted(.files))
        #expect(status.scope(.automation) == nil)
        #expect(status.scope(.files) == nil)
    }

    @Test func fullDiskAccessCoversFoldersUntilRevoked() {
        var status = PermissionStatus()
        status.control = true
        status.screen = true
        status.disk = true
        status.mic = .granted
        status.apps = ["Finder"]
        #expect(Permission.allCases.allSatisfy { status.granted($0) })
        #expect(status.scope(.files) == "Covered by Full Disk Access")
        status.disk = false
        #expect(!status.granted(.files))
        #expect(!status.granted(.disk))
        #expect(status.granted(.control))
        #expect(status.granted(.microphone))
        #expect(status.granted(.screen))
    }
}
