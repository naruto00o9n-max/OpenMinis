import SwiftUI

/// A persistent, isolated planning surface for long-running agent work.
/// Execution remains opt-in: this view never bypasses the app's existing tool
/// permissions or writes outside its own workspace directory.
struct AgentWorkspaceView: View {
    @StateObject private var store = AgentWorkspaceStore.shared
    @State private var showNewRun = false

    var body: some View {
        List {
            if store.runs.isEmpty {
                ContentUnavailableView("No Agent Workspaces", systemImage: "square.stack.3d.up",
                    description: Text("Create a workspace to plan a multi-step task, review its steps, and keep its files separate from chat."))
            } else {
                Section("Recent Workspaces") {
                    ForEach(store.runs) { run in
                        NavigationLink { AgentRunDetailView(runID: run.id) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack { Text(run.title).font(.headline); Spacer(); AgentRunStatusBadge(status: run.status) }
                                Text(run.goal).lineLimit(2).foregroundStyle(.secondary)
                                Text("\(run.steps.filter { $0.status == .completed }.count)/\(run.steps.count) steps complete")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete(perform: store.delete)
                }
            }
        }
        .navigationTitle("Agent Workspace")
        .toolbar { Button { showNewRun = true } label: { Image(systemName: "plus") } }
        .sheet(isPresented: $showNewRun) { AgentRunComposer(store: store) }
    }
}

private struct AgentRunComposer: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: AgentWorkspaceStore
    @State private var goal = ""
    @State private var title = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("Goal") {
                    TextField("What should the agent accomplish?", text: $goal, axis: .vertical)
                        .lineLimit(4...8)
                }
                Section("Workspace") {
                    TextField("Workspace name (optional)", text: $title)
                    Text("A workspace starts with a reviewable plan. Start execution only after you approve each sensitive action.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("New Agent Workspace")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Create") { store.create(goal: goal, title: title); dismiss() }.disabled(goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }
        }
    }
}

private struct AgentRunDetailView: View {
    let runID: UUID
    @StateObject private var store = AgentWorkspaceStore.shared
    private var run: AgentRun? { store.runs.first { $0.id == runID } }
    var body: some View {
        Group {
            if let run {
                List {
                    Section("Goal") { Text(run.goal) }
                    Section("Plan") {
                        ForEach(run.steps) { step in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: step.status.symbol).foregroundStyle(step.status.color)
                                VStack(alignment: .leading) { Text(step.title); Text(step.detail).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    Section("Safety") {
                        Label("Files stay in this workspace until you explicitly approve an export or external change.", systemImage: "lock.shield")
                        Text("This foundation stores the plan and status separately; execution must continue through the app's existing permissioned agent tools.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle(run.title)
            } else { ContentUnavailableView("Workspace not found", systemImage: "exclamationmark.triangle") }
        }
    }
}

private struct AgentRunStatusBadge: View {
    let status: AgentRun.Status
    var body: some View { Text(status.rawValue).font(.caption.weight(.medium)).foregroundStyle(status.color).padding(.horizontal, 7).padding(.vertical, 3).background(status.color.opacity(0.14), in: Capsule()) }
}

struct AgentRun: Identifiable, Codable {
    enum Status: String, Codable { case planned = "Planned", awaitingApproval = "Needs Approval", running = "Running", completed = "Completed", blocked = "Blocked"
        var symbol: String { switch self { case .planned: "list.number"; case .awaitingApproval: "hand.raised"; case .running: "arrow.triangle.2.circlepath"; case .completed: "checkmark.circle.fill"; case .blocked: "exclamationmark.triangle.fill" } }
        var color: Color { switch self { case .planned: .blue; case .awaitingApproval: .orange; case .running: .purple; case .completed: .green; case .blocked: .red } }
    }
    struct Step: Identifiable, Codable { let id: UUID; let title: String; let detail: String; var status: Status }
    let id: UUID; var title: String; let goal: String; var status: Status; let createdAt: Date; var steps: [Step]
}

@MainActor final class AgentWorkspaceStore: ObservableObject {
    static let shared = AgentWorkspaceStore()
    @Published private(set) var runs: [AgentRun] = [] { didSet { save() } }
    private let url: URL
    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ZEUSAgent", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        url = base.appendingPathComponent("agent-workspaces.json")
        runs = (try? JSONDecoder().decode([AgentRun].self, from: Data(contentsOf: url))) ?? []
    }
    func create(goal: String, title: String) {
        let clean = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let run = AgentRun(id: UUID(), title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(clean.prefix(48)) : title, goal: clean, status: .planned, createdAt: .now, steps: [
            .init(id: UUID(), title: "Understand the goal", detail: "Review requirements, constraints, and success criteria.", status: .planned),
            .init(id: UUID(), title: "Create an execution plan", detail: "Break work into reviewable, permission-aware steps.", status: .planned),
            .init(id: UUID(), title: "Execute after approval", detail: "Use the existing agent tools and permissions for each sensitive action.", status: .awaitingApproval),
            .init(id: UUID(), title: "Validate deliverables", detail: "Run relevant checks and present the resulting files.", status: .planned)
        ])
        runs.insert(run, at: 0)
    }
    func delete(at offsets: IndexSet) { runs.remove(atOffsets: offsets) }
    private func save() { try? JSONEncoder().encode(runs).write(to: url, options: .atomic) }
}
