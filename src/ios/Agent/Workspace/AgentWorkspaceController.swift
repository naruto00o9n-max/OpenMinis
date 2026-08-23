import Foundation
import SwiftUI

@MainActor
final class AgentWorkspaceController: ObservableObject {
    @Published var runs: [AgentRun] = []
    @Published var steps: [AgentRunStep] = []
    @Published var events: [AgentRunEvent] = []
    @Published var files: [AgentRunFile] = []
    @Published var taskText = ""
    @Published var isAdvancedExpanded = false
    private var activeChatVM: AIChatViewModel?

    func load() { Task { self.runs = (try? await AgentRunStore.shared.listRuns()) ?? [] } }
    func create(task: String = "") async -> AgentRun? { do { let run = try await AgentRunStore.shared.createRun(task: task); runs = try await AgentRunStore.shared.listRuns(); return run } catch { return nil } }
    func requestClarification(for run: AgentRun) async {
        await appendEvent(runId: run.id, kind: "clarification", summary: String(localized: "Requested structured clarifications from the model."), detail: nil)
        await runExistingAgentLoop(run: run, instruction: clarificationPrompt(run.task, workspace: run.workspacePath))
    }
    func generatePlan(for run: AgentRun, answers: String) async {
        await appendEvent(runId: run.id, kind: "plan", summary: String(localized: "Requested a model-generated execution plan."), detail: nil)
        await runExistingAgentLoop(run: run, instruction: planPrompt(task: run.task, answers: answers, workspace: run.workspacePath))
    }
    func approveAndStart(_ run: AgentRun) async { var r=run; guard AgentRunStateMachine.canTransition(from:r.status,to:.running) else { return }; r.status = .running; r.updatedAt=Date(); try? await AgentRunStore.shared.upsert(r); load(); await appendEvent(runId: r.id, kind: "execution", summary: String(localized: "Started execution with the existing agent loop."), detail: nil); await runExistingAgentLoop(run: r, instruction: executionPrompt(r)) }
    func stop(_ run: AgentRun) async { activeChatVM?.stopCurrentCommand(); var r=run; if AgentRunStateMachine.canTransition(from:r.status,to:.cancelled){ r.status = .cancelled; r.updatedAt=Date(); try? await AgentRunStore.shared.upsert(r); load(); await appendEvent(runId:r.id,kind:"cancelled",summary:String(localized:"Agent run stopped."),detail:nil) } }
    private func appendEvent(runId:String, kind:String, summary:String, detail:String?) async { events.insert(AgentRunEvent(id:UUID().uuidString,runId:runId,stepId:nil,createdAt:Date(),kind:kind,summary:AgentWorkspaceSecurity.redact(summary),detail:detail.map(AgentWorkspaceSecurity.redact)), at:0) }
    private func runExistingAgentLoop(run: AgentRun, instruction: String) async { let vm=AIChatViewModel(); activeChatVM=vm; vm.draftId = "__agent__\(run.id)"; vm.inputText = instruction; vm.send(); await appendEvent(runId:run.id,kind:"agentLoop",summary:String(localized:"Dispatched to runAgentLoop through AIChatViewModel."),detail:"workspace=\(run.workspacePath)") }
    private func clarificationPrompt(_ task:String, workspace:String)->String { """
You are running inside Agent Workspace. Workspace: \(workspace). Do not execute tools yet. Analyze missing information for this long-running task and return structured clarification questions as JSON and concise Markdown. Task: \(task)
""" }
    private func planPrompt(task:String, answers:String, workspace:String)->String { """
You are running inside Agent Workspace. Workspace: \(workspace). Generate a real 10-15 step numbered execution plan from the model, not a template. Include title, description, reason, likely tools, expected files, approval requirement, and expected output per step. Task: \(task). User answers: \(answers)
""" }
    private func executionPrompt(_ run:AgentRun)->String { """
Execute the approved AgentRun \(run.id) only inside workspace \(run.workspacePath). Respect policy \(run.approvalPolicy.rawValue), network=\(run.permissions.allowNetwork), shell=\(run.permissions.allowShell), fileMutation=\(run.permissions.allowFileMutation). Stop and ask before sensitive actions. Redact secrets. Task: \(run.task)
""" }
}
