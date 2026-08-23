import SwiftUI

struct AgentWorkspaceView: View {
    @StateObject private var controller = AgentWorkspaceController()
    @State var run: AgentRun
    @State private var answers = ""
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 16) {
            header
            goal
            plan
            timeline
            files
        }.padding() }
        .navigationTitle("Agent Workspace")
        .task { controller.load(); controller.load(runId: run.id) }
    }
    private var header: some View { VStack(alignment:.leading,spacing:8) {
        TextField("Title", text: $run.title).font(.title2.bold())
        HStack { Label(run.status.rawValue.capitalized, systemImage:"circle.dotted"); Text(run.selectedModelGroup ?? String(localized:"Default model group")); Text("0s"); Text("\(controller.steps.count) steps") }.font(.caption).foregroundStyle(.secondary)
        HStack { Button(role:.destructive) { Task { await controller.stop(run) } } label: { Label("Stop", systemImage:"stop.circle") }
            Button { Task { await controller.approveAndStart(run) } } label: { Label("Resume", systemImage:"play.circle") }.disabled(run.status == .running)
        }.buttonStyle(.bordered)
    }.padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius:16)) }
    private var goal: some View { VStack(alignment:.leading) { Text("Goal").font(.headline); TextEditor(text:$run.task).frame(minHeight:110).overlay(RoundedRectangle(cornerRadius:10).stroke(.quaternary)); DisclosureGroup("Advanced Options", isExpanded:$controller.isAdvancedExpanded) { Toggle("Allow network", isOn:$run.permissions.allowNetwork); Toggle("Allow shell execution", isOn:$run.permissions.allowShell); Toggle("Allow file changes", isOn:$run.permissions.allowFileMutation); Toggle("Require approval for sensitive actions", isOn:$run.permissions.requireSensitiveApproval); Picker("Approval Policy", selection:$run.approvalPolicy) { Text("Ask every time").tag(AgentRunApprovalPolicy.askEveryTime); Text("Workspace only").tag(AgentRunApprovalPolicy.allowWithinWorkspaceOnly); Text("Trusted tools").tag(AgentRunApprovalPolicy.allowTrustedTools) } }; HStack { Button("Ask Clarifying Questions") { Task { await controller.requestClarification(for: run) } }; Button("Generate Plan") { Task { await controller.generatePlan(for: run, answers: answers) } } }; TextField("Clarification answers", text:$answers, axis:.vertical).textFieldStyle(.roundedBorder) } }
    private var plan: some View { VStack(alignment:.leading) { Text("Plan").font(.headline); if controller.steps.isEmpty { ContentUnavailableView("No plan yet", systemImage:"list.number", description:Text("Generate a model-backed plan before execution.")) } else { ForEach(controller.steps) { s in Label("\(s.stepIndex). \(s.title)", systemImage: s.status == .succeeded ? "checkmark.circle" : "circle") } }; Button("Approve and Start Execution") { Task { await controller.approveAndStart(run) } }.buttonStyle(.borderedProminent) } }
    private var timeline: some View { VStack(alignment:.leading) { Text("Live Execution").font(.headline); ForEach(controller.events) { e in VStack(alignment:.leading) { Text(e.summary); if let d=e.detail { Text(d).font(.caption).foregroundStyle(.secondary) } }.padding(.vertical,4) } } }
    private var files: some View { VStack(alignment:.leading) { Text("Files and Results").font(.headline); Text(run.workspacePath).font(.caption).foregroundStyle(.secondary); Button { } label: { Label("Open Workspace", systemImage:"folder") }; ForEach(controller.files) { f in Text(f.relativePath) } } }
}

struct AgentRunListView: View {
    @StateObject private var controller = AgentWorkspaceController()
    var body: some View { List { ForEach(controller.runs) { run in NavigationLink(value: "agent:\(run.id)") { Label(run.title, systemImage:"briefcase") } } }.navigationTitle("Agent Workspaces").task{controller.load()} }
}
