import Foundation

enum AgentRunStatus: String, Codable, CaseIterable {
    case planned, running, waitingForApproval, blocked, completed, failed, cancelled
}

enum AgentRunStepStatus: String, Codable, CaseIterable {
    case pending, running, succeeded, failed, skipped, needsApproval
}

enum AgentRunApprovalPolicy: String, Codable, CaseIterable {
    case askEveryTime, allowWithinWorkspaceOnly, allowTrustedTools
}

struct AgentRunBudget: Codable, Hashable {
    var timeLimitSeconds: Int
    var tokenLimit: Int
    var maxToolRepeats: Int
    static let `default` = AgentRunBudget(timeLimitSeconds: 3600, tokenLimit: 120_000, maxToolRepeats: 8)
}

struct AgentRunPermissions: Codable, Hashable {
    var allowNetwork: Bool
    var allowShell: Bool
    var allowFileMutation: Bool
    var requireSensitiveApproval: Bool
    static let `default` = AgentRunPermissions(allowNetwork: true, allowShell: true, allowFileMutation: true, requireSensitiveApproval: true)
}

struct AgentRun: Identifiable, Codable, Hashable {
    let id: String
    var title: String
    var workspacePath: String
    var createdAt: Date
    var updatedAt: Date
    var task: String
    var status: AgentRunStatus
    var selectedModelGroup: String?
    var budget: AgentRunBudget
    var approvalPolicy: AgentRunApprovalPolicy
    var permissions: AgentRunPermissions
    var linkedSessionId: String?
    var errorSummary: String?
    var resultSummary: String?
}

struct AgentRunStep: Identifiable, Codable, Hashable {
    let id: String
    let runId: String
    var stepIndex: Int
    var title: String
    var detail: String
    var reason: String
    var tools: [String]
    var expectedFiles: [String]
    var requiresApproval: Bool
    var expectedOutput: String
    var status: AgentRunStepStatus
    var failureReason: String?
    var startedAt: Date?
    var endedAt: Date?
}

struct AgentRunEvent: Identifiable, Codable, Hashable {
    let id: String
    let runId: String
    var stepId: String?
    var createdAt: Date
    var kind: String
    var summary: String
    var detail: String?
}

struct AgentRunFile: Identifiable, Codable, Hashable {
    let id: String
    let runId: String
    var relativePath: String
    var kind: String
    var byteCount: Int64
    var updatedAt: Date
}

struct AgentRunApproval: Identifiable, Codable, Hashable {
    let id: String
    let runId: String
    var stepId: String?
    var action: String
    var reason: String
    var status: String
    var createdAt: Date
    var resolvedAt: Date?
}

enum AgentRunStateMachine {
    static func canTransition(from: AgentRunStatus, to: AgentRunStatus) -> Bool {
        if from == to { return true }
        switch (from, to) {
        case (.planned, .waitingForApproval), (.planned, .running), (.planned, .cancelled),
             (.waitingForApproval, .running), (.waitingForApproval, .cancelled),
             (.running, .waitingForApproval), (.running, .blocked), (.running, .completed), (.running, .failed), (.running, .cancelled),
             (.blocked, .running), (.blocked, .failed),
             (.failed, .running):
            return true
        default:
            return false
        }
    }
}

enum AgentWorkspaceSecurity {
    static func isPath(_ path: String, inside workspace: String) -> Bool {
        let candidate = URL(fileURLWithPath: path).standardizedFileURL.path
        let root = URL(fileURLWithPath: workspace).standardizedFileURL.path
        return candidate == root || candidate.hasPrefix(root + "/")
    }

    static func safeRelativePath(_ path: String, workspace: String) -> String? {
        guard isPath(path, inside: workspace) else { return nil }
        let root = URL(fileURLWithPath: workspace).standardizedFileURL.path
        let candidate = URL(fileURLWithPath: path).standardizedFileURL.path
        if candidate == root { return "." }
        return String(candidate.dropFirst(root.count + 1))
    }

    static func redact(_ text: String) -> String {
        var output = text.replacingOccurrences(
            of: #"(?i)(api[_-]?key|token|secret|password|authorization)\s*[:=]\s*[^\s,;]+"#,
            with: "$1=[REDACTED]",
            options: .regularExpression
        )
        output = output.replacingOccurrences(of: #"(?i)bearer\s+[A-Za-z0-9._\-]+"#, with: "Bearer [REDACTED]", options: .regularExpression)
        return output
    }
}

enum AgentWorkspacePlanParser {
    struct DecodedPlan: Decodable { let steps: [DecodedStep] }
    struct DecodedStep: Decodable {
        let title: String
        let description: String?
        let reason: String?
        let tools: [String]?
        let expectedFiles: [String]?
        let requiresApproval: Bool?
        let expectedOutput: String?
    }

    static func parse(runId: String, modelText: String) -> [AgentRunStep] {
        let json = extractJSONObject(from: modelText) ?? modelText
        if let data = json.data(using: .utf8), let plan = try? JSONDecoder().decode(DecodedPlan.self, from: data) {
            return plan.steps.enumerated().map { index, step in
                AgentRunStep(
                    id: UUID().uuidString,
                    runId: runId,
                    stepIndex: index + 1,
                    title: step.title,
                    detail: step.description ?? "",
                    reason: step.reason ?? "",
                    tools: step.tools ?? [],
                    expectedFiles: step.expectedFiles ?? [],
                    requiresApproval: step.requiresApproval ?? false,
                    expectedOutput: step.expectedOutput ?? "",
                    status: (step.requiresApproval ?? false) ? .needsApproval : .pending,
                    failureReason: nil,
                    startedAt: nil,
                    endedAt: nil
                )
            }
        }
        return []
    }

    private static func extractJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start <= end else { return nil }
        return String(text[start...end])
    }
}
