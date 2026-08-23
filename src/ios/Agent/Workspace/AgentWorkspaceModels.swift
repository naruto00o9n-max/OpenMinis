import Foundation

enum AgentRunStatus: String, Codable, CaseIterable { case planned, running, waitingForApproval, blocked, completed, failed, cancelled }
enum AgentRunStepStatus: String, Codable, CaseIterable { case pending, running, succeeded, failed, skipped, needsApproval }
enum AgentRunApprovalPolicy: String, Codable, CaseIterable { case askEveryTime, allowWithinWorkspaceOnly, allowTrustedTools }

struct AgentRunBudget: Codable, Hashable { var timeLimitSeconds: Int; var tokenLimit: Int; var maxToolRepeats: Int
    static let `default` = AgentRunBudget(timeLimitSeconds: 3600, tokenLimit: 120000, maxToolRepeats: 8)
}
struct AgentRunPermissions: Codable, Hashable { var allowNetwork: Bool; var allowShell: Bool; var allowFileMutation: Bool; var requireSensitiveApproval: Bool
    static let `default` = AgentRunPermissions(allowNetwork: true, allowShell: true, allowFileMutation: true, requireSensitiveApproval: true)
}
struct AgentRun: Identifiable, Codable, Hashable { let id: String; var title: String; var workspacePath: String; var createdAt: Date; var updatedAt: Date; var task: String; var status: AgentRunStatus; var selectedModelGroup: String?; var budget: AgentRunBudget; var approvalPolicy: AgentRunApprovalPolicy; var permissions: AgentRunPermissions; var linkedSessionId: String?; var errorSummary: String?; var resultSummary: String? }
struct AgentRunStep: Identifiable, Codable, Hashable { let id: String; let runId: String; var stepIndex: Int; var title: String; var detail: String; var reason: String; var tools: [String]; var expectedFiles: [String]; var requiresApproval: Bool; var expectedOutput: String; var status: AgentRunStepStatus; var failureReason: String?; var startedAt: Date?; var endedAt: Date? }
struct AgentRunEvent: Identifiable, Codable, Hashable { let id: String; let runId: String; var stepId: String?; var createdAt: Date; var kind: String; var summary: String; var detail: String? }
struct AgentRunFile: Identifiable, Codable, Hashable { let id: String; let runId: String; var relativePath: String; var kind: String; var byteCount: Int64; var updatedAt: Date }
struct AgentRunApproval: Identifiable, Codable, Hashable { let id: String; let runId: String; var stepId: String?; var action: String; var reason: String; var status: String; var createdAt: Date; var resolvedAt: Date? }

enum AgentRunStateMachine { static func canTransition(from: AgentRunStatus, to: AgentRunStatus) -> Bool { switch (from,to) { case (.planned,.waitingForApproval),(.planned,.running),(.planned,.cancelled),(.waitingForApproval,.running),(.waitingForApproval,.cancelled),(.running,.waitingForApproval),(.running,.blocked),(.running,.completed),(.running,.failed),(.running,.cancelled),(.blocked,.running),(.blocked,.failed),(.failed,.running): return true; default: return from == to } } }

enum AgentWorkspaceSecurity { static func isPath(_ path: String, inside workspace: String) -> Bool { let p=URL(fileURLWithPath:path).standardizedFileURL.path; let w=URL(fileURLWithPath:workspace).standardizedFileURL.path; return p == w || p.hasPrefix(w + "/") }
    static func redact(_ text: String) -> String { text.replacingOccurrences(of: #"(?i)(api[_-]?key|token|secret|password)\s*[:=]\s*[^\s,;]+"#, with: "$1=[REDACTED]", options: .regularExpression) }
}
