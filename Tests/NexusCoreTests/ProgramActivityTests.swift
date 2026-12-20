import Testing
@testable import NexusCore

struct ProgramActivityTests {
    @Test func rootReportsDistinguishWorkFromWaitingOrStopping() {
        #expect(ProgramActivity.isWorking(in: "state=working:app=codex") == true)
        for state in ["idle", "done", "blocked", "error", "clear"] {
            #expect(ProgramActivity.isWorking(in: "app=codex:state=\(state)") == false)
        }
        #expect(ProgramActivity.isWorking(in: "state=blocked:id=startup/trust") == nil)
        #expect(ProgramActivity.isWorking(in: "state=unknown") == nil)
        #expect(ProgramActivity.isWorking(in: "?") == nil)
    }
}
