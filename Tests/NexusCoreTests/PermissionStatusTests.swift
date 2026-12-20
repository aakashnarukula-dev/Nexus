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
        status.targets = [AutomationTarget(id: "com.apple.Safari", name: "Safari", authorized: true)]
        #expect(status.granted(.files))
        #expect(status.scope(.files) == "Verified for Documents")
        #expect(status.granted(.automation))
        #expect(status.scope(.automation) == "Verified for Safari")
        #expect(!status.granted(.control))
        #expect(!status.granted(.disk))
        status.targets = []
        status.folders = []
        #expect(!status.granted(.automation))
        #expect(!status.granted(.files))
        #expect(status.scope(.automation) == nil)
        #expect(status.scope(.files) == nil)
    }

    @Test func requestsAreSpecificToTheSelectedAppAndLiveGrants() {
        var status = PermissionStatus()
        let chrome = AutomationTarget(id: "com.google.Chrome", name: "Chrome", authorized: false)
        let safari = AutomationTarget(id: "com.apple.Safari", name: "Safari", authorized: true)
        status.targets = [chrome, safari]
        #expect(status.granted(.automation))
        #expect(status.scope(.automation) == "Verified for Safari")
        #expect(!status.allows(.automation(chrome)))
        #expect(status.allows(.automation(safari)))
        #expect(!status.allows(.screen))
        status.screen = true
        status.targets = [AutomationTarget(id: chrome.id, name: chrome.name, authorized: true)]
        #expect(status.allows(.screen))
        #expect(status.allows(.automation(chrome)))
        #expect(!status.allows(.automation(safari)))
        status.targets = [chrome]
        #expect(!status.granted(.automation))
        #expect(!status.allows(.automation(chrome)))
    }

    @Test func fullDiskAccessCoversFoldersUntilRevoked() {
        var status = PermissionStatus()
        status.control = true
        status.screen = true
        status.disk = true
        status.mic = .granted
        status.targets = [AutomationTarget(id: "com.apple.finder", name: "Finder", authorized: true)]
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
