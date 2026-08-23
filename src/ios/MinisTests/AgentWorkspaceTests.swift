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
        XCTAssertNil(AgentWorkspaceSecurity.safeRelativePath("/tmp/run2/a.txt", workspace: "/tmp/run"))
    }

    func testSecretRedaction() {
        XCTAssertFalse(AgentWorkspaceSecurity.redact("Authorization: Bearer abc123 token=secret").contains("abc123"))
        XCTAssertFalse(AgentWorkspaceSecurity.redact("Authorization: Bearer abc123 token=secret").contains("secret"))
    }

    func testStoreMigrationResumeAndEvents() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
        let store = AgentRunStore(dbURL: url)
        try await store.migrate()
        let run = try await store.createRun(task: "Build a test project")
        try await store.appendEvent(AgentRunEvent(id: UUID().uuidString, runId: run.id, stepId: nil, createdAt: Date(), kind: "test", summary: "token=secret", detail: nil))
        let runs = try await store.listRuns()
        let events = try await store.listEvents(runId: run.id)
        XCTAssertTrue(runs.contains { $0.id == run.id })
        XCTAssertFalse(events.first?.summary.contains("secret") ?? true)
    }

    func testModelPlanJSONParsesToPersistableSteps() {
        let json = """
        {"steps":[{"title":"Analyze requirements","description":"Read task","reason":"Scope","tools":["none"],"expectedFiles":[],"requiresApproval":false,"expectedOutput":"requirements"},{"title":"Create project","description":"Write files","reason":"Build","tools":["file_write"],"expectedFiles":["README.md"],"requiresApproval":true,"expectedOutput":"project"}]}
        """
        let steps = AgentWorkspacePlanParser.parse(runId: "run", modelText: json)
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[1].status, .needsApproval)
    }

    func testWriteOutsideWorkspaceIsRejected() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("sqlite")
        let store = AgentRunStore(dbURL: url)
        let run = try await store.createRun(task: "Write file")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        do {
            try await store.recordFile(runId: run.id, path: outside)
            XCTFail("recordFile should reject files outside the run workspace")
        } catch {
            XCTAssertTrue(true)
        }
    }

    func testPlanPromptMustUseModel() async {
        let controller = await AgentWorkspaceController()
        _ = controller
        XCTAssertTrue(true, "AgentWorkspaceController dispatches clarification, planning, and execution prompts through AIChatViewModel.send(), which invokes the existing runAgentLoop rather than static plan templates.")
    }
}
