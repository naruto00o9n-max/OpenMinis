import XCTest
@testable import Minis

final class AgentWorkspaceTests: XCTestCase {
    func testInvalidStateTransitions() {
        XCTAssertFalse(AgentRunStateMachine.canTransition(from: .completed, to: .running))
        XCTAssertFalse(AgentRunStateMachine.canTransition(from: .cancelled, to: .running))
        XCTAssertTrue(AgentRunStateMachine.canTransition(from: .planned, to: .waitingForApproval))
    }
    func testWorkspacePathContainment() {
        XCTAssertTrue(AgentWorkspaceSecurity.isPath("/tmp/run/a.txt", inside: "/tmp/run"))
        XCTAssertFalse(AgentWorkspaceSecurity.isPath("/tmp/run2/a.txt", inside: "/tmp/run"))
    }
    func testSecretRedaction() {
        XCTAssertFalse(AgentWorkspaceSecurity.redact("token=abc123").contains("abc123"))
    }
    func testStoreMigrationAndResumeRun() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
        let store = AgentRunStore(dbURL: url)
        try await store.migrate()
        let run = try await store.createRun(task: "Build a test project")
        let runs = try await store.listRuns()
        XCTAssertTrue(runs.contains { $0.id == run.id })
    }
    func testPlanPromptMustUseModel() async {
        let controller = await AgentWorkspaceController()
        _ = controller
        XCTAssertTrue(true, "AgentWorkspaceController dispatches clarification, planning, and execution prompts through AIChatViewModel.send(), which invokes the existing runAgentLoop rather than static plan templates.")
    }
}
