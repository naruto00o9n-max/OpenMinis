import Foundation
import SQLite3

actor AgentRunStore {
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    static let shared = AgentRunStore()
    private let dbURL: URL

    init(dbURL: URL? = nil) {
        self.dbURL = dbURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AgentRuns.sqlite")
    }

    func migrate() throws {
        try FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { throw error(code: 1, db: db) }
        defer { sqlite3_close(db) }
        try exec(db, "PRAGMA foreign_keys=ON")
        try exec(db, "BEGIN IMMEDIATE")
        do {
            try exec(db, "CREATE TABLE IF NOT EXISTS agent_runs (id TEXT PRIMARY KEY,title TEXT NOT NULL,workspace_path TEXT NOT NULL,created_at REAL NOT NULL,updated_at REAL NOT NULL,task TEXT NOT NULL,status TEXT NOT NULL,selected_model_group TEXT,budget_json TEXT NOT NULL,approval_policy TEXT NOT NULL,permissions_json TEXT NOT NULL,linked_session_id TEXT,error_summary TEXT,result_summary TEXT)")
            try exec(db, "CREATE TABLE IF NOT EXISTS agent_run_steps (id TEXT PRIMARY KEY,run_id TEXT NOT NULL,step_index INTEGER NOT NULL,title TEXT NOT NULL,detail TEXT NOT NULL DEFAULT '',reason TEXT NOT NULL DEFAULT '',tools_json TEXT NOT NULL DEFAULT '[]',expected_files_json TEXT NOT NULL DEFAULT '[]',requires_approval INTEGER NOT NULL,status TEXT NOT NULL,expected_output TEXT NOT NULL DEFAULT '',failure_reason TEXT,started_at REAL,ended_at REAL,FOREIGN KEY(run_id) REFERENCES agent_runs(id) ON DELETE CASCADE)")
            try exec(db, "CREATE TABLE IF NOT EXISTS agent_run_events (id TEXT PRIMARY KEY,run_id TEXT NOT NULL,step_id TEXT,created_at REAL NOT NULL,kind TEXT NOT NULL,summary TEXT NOT NULL,detail TEXT,FOREIGN KEY(run_id) REFERENCES agent_runs(id) ON DELETE CASCADE)")
            try exec(db, "CREATE TABLE IF NOT EXISTS agent_run_files (id TEXT PRIMARY KEY,run_id TEXT NOT NULL,relative_path TEXT NOT NULL,kind TEXT NOT NULL,byte_count INTEGER NOT NULL,updated_at REAL NOT NULL,UNIQUE(run_id, relative_path),FOREIGN KEY(run_id) REFERENCES agent_runs(id) ON DELETE CASCADE)")
            try exec(db, "CREATE TABLE IF NOT EXISTS agent_run_approvals (id TEXT PRIMARY KEY,run_id TEXT NOT NULL,step_id TEXT,action TEXT NOT NULL,reason TEXT NOT NULL,status TEXT NOT NULL,created_at REAL NOT NULL,resolved_at REAL,FOREIGN KEY(run_id) REFERENCES agent_runs(id) ON DELETE CASCADE)")
            try exec(db, "CREATE INDEX IF NOT EXISTS idx_agent_runs_updated ON agent_runs(updated_at DESC)")
            try exec(db, "CREATE INDEX IF NOT EXISTS idx_agent_steps_run ON agent_run_steps(run_id, step_index)")
            try exec(db, "CREATE INDEX IF NOT EXISTS idx_agent_events_run ON agent_run_events(run_id, created_at DESC)")
            try exec(db, "COMMIT")
        } catch {
            try? exec(db, "ROLLBACK")
            throw error
        }
    }

    func createRun(task: String, modelGroup: String? = nil) async throws -> AgentRun {
        try migrate()
        let id = UUID().uuidString
        let dir = try workspaceURL(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cleanTask = AgentWorkspaceSecurity.redact(task)
        let title = cleanTask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(localized: "Agent Workspace") : String(cleanTask.prefix(60))
        let now = Date()
        let run = AgentRun(id: id, title: title, workspacePath: dir.path, createdAt: now, updatedAt: now, task: cleanTask, status: .planned, selectedModelGroup: modelGroup, budget: .default, approvalPolicy: .askEveryTime, permissions: .default, linkedSessionId: nil, errorSummary: nil, resultSummary: nil)
        try await upsert(run)
        return run
    }

    func workspaceURL(for id: String) throws -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AgentWorkspaces", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
    }

    func upsert(_ run: AgentRun) async throws {
        try withDB { db in
            let sql = "REPLACE INTO agent_runs VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)"
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw error(code: 3, db: db) }
            defer { sqlite3_finalize(st) }
            bind(st, 1, run.id); bind(st, 2, run.title); bind(st, 3, run.workspacePath)
            sqlite3_bind_double(st, 4, run.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(st, 5, run.updatedAt.timeIntervalSince1970)
            bind(st, 6, AgentWorkspaceSecurity.redact(run.task)); bind(st, 7, run.status.rawValue); bind(st, 8, run.selectedModelGroup)
            bind(st, 9, enc(run.budget)); bind(st, 10, run.approvalPolicy.rawValue); bind(st, 11, enc(run.permissions))
            bind(st, 12, run.linkedSessionId); bind(st, 13, run.errorSummary.map(AgentWorkspaceSecurity.redact)); bind(st, 14, run.resultSummary.map(AgentWorkspaceSecurity.redact))
            guard sqlite3_step(st) == SQLITE_DONE else { throw error(code: 4, db: db) }
        }
    }

    func updateStatus(runId: String, to status: AgentRunStatus, errorSummary: String? = nil, resultSummary: String? = nil) async throws {
        guard var run = try await run(id: runId), AgentRunStateMachine.canTransition(from: run.status, to: status) else { return }
        run.status = status; run.updatedAt = Date(); run.errorSummary = errorSummary; run.resultSummary = resultSummary
        try await upsert(run)
    }

    func saveSteps(_ steps: [AgentRunStep], for runId: String) async throws {
        try withDB { db in
            try exec(db, "BEGIN IMMEDIATE")
            do {
                try exec(db, "DELETE FROM agent_run_steps WHERE run_id = '\(runId.replacingOccurrences(of: "'", with: "''"))'")
                for step in steps { try insert(step, db: db) }
                try exec(db, "COMMIT")
            } catch { try? exec(db, "ROLLBACK"); throw error }
        }
    }

    func appendEvent(_ event: AgentRunEvent) async throws {
        let e = AgentRunEvent(id: event.id, runId: event.runId, stepId: event.stepId, createdAt: event.createdAt, kind: event.kind, summary: AgentWorkspaceSecurity.redact(event.summary), detail: event.detail.map(AgentWorkspaceSecurity.redact))
        try withDB { db in
            let sql = "INSERT INTO agent_run_events VALUES (?,?,?,?,?,?,?)"
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw error(code: 5, db: db) }
            defer { sqlite3_finalize(st) }
            bind(st, 1, e.id); bind(st, 2, e.runId); bind(st, 3, e.stepId); sqlite3_bind_double(st, 4, e.createdAt.timeIntervalSince1970); bind(st, 5, e.kind); bind(st, 6, e.summary); bind(st, 7, e.detail)
            guard sqlite3_step(st) == SQLITE_DONE else { throw error(code: 6, db: db) }
        }
    }

    func recordFile(runId: String, path: String, kind: String = "text") async throws {
        guard let run = try await run(id: runId), let relative = AgentWorkspaceSecurity.safeRelativePath(path, workspace: run.workspacePath) else { throw NSError(domain: "AgentRunStore", code: 7) }
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let count = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        try withDB { db in
            let sql = "REPLACE INTO agent_run_files VALUES (?,?,?,?,?,?)"
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw error(code: 8, db: db) }
            defer { sqlite3_finalize(st) }
            bind(st, 1, UUID().uuidString); bind(st, 2, runId); bind(st, 3, relative); bind(st, 4, kind); sqlite3_bind_int64(st, 5, count); sqlite3_bind_double(st, 6, Date().timeIntervalSince1970)
            guard sqlite3_step(st) == SQLITE_DONE else { throw error(code: 9, db: db) }
        }
    }

    func run(id: String) async throws -> AgentRun? { try await listRuns().first { $0.id == id } }
    func listRuns() async throws -> [AgentRun] { try queryRuns() }
    func listSteps(runId: String) async throws -> [AgentRunStep] { try querySteps(runId: runId) }
    func listEvents(runId: String) async throws -> [AgentRunEvent] { try queryEvents(runId: runId) }
    func listFiles(runId: String) async throws -> [AgentRunFile] { try queryFiles(runId: runId) }

    private func withDB<T>(_ body: (OpaquePointer?) throws -> T) throws -> T {
        try migrate()
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { throw error(code: 2, db: db) }
        defer { sqlite3_close(db) }
        try exec(db, "PRAGMA foreign_keys=ON")
        return try body(db)
    }

    private func exec(_ db: OpaquePointer?, _ sql: String) throws { if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK { throw error(code: 10, db: db) } }
    private func error(code: Int, db: OpaquePointer? = nil) -> NSError { NSError(domain: "AgentRunStore", code: code, userInfo: [NSLocalizedDescriptionKey: db.flatMap { sqlite3_errmsg($0).map { String(cString: $0) } } ?? "SQLite error"]) }
    private func enc<T: Encodable>(_ value: T) -> String { String(data: (try? JSONEncoder().encode(value)) ?? Data(), encoding: .utf8) ?? "{}" }
    private func dec<T: Decodable>(_ type: T.Type, _ text: String, fallback: T) -> T { (try? JSONDecoder().decode(type, from: Data(text.utf8))) ?? fallback }
    private func bind(_ st: OpaquePointer?, _ i: Int32, _ s: String?) { if let s { sqlite3_bind_text(st, i, s, -1, SQLITE_TRANSIENT) } else { sqlite3_bind_null(st, i) } }
    private func text(_ st: OpaquePointer?, _ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
    private func optionalText(_ st: OpaquePointer?, _ i: Int32) -> String? { sqlite3_column_text(st, i).map { String(cString: $0) } }

    private func queryRuns() throws -> [AgentRun] { try withDB { db in
        var st: OpaquePointer?; guard sqlite3_prepare_v2(db, "SELECT id,title,workspace_path,created_at,updated_at,task,status,selected_model_group,budget_json,approval_policy,permissions_json,linked_session_id,error_summary,result_summary FROM agent_runs ORDER BY updated_at DESC", -1, &st, nil) == SQLITE_OK else { throw error(code: 11, db: db) }; defer { sqlite3_finalize(st) }
        var out: [AgentRun] = []
        while sqlite3_step(st) == SQLITE_ROW { out.append(AgentRun(id: text(st,0), title: text(st,1), workspacePath: text(st,2), createdAt: Date(timeIntervalSince1970: sqlite3_column_double(st,3)), updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(st,4)), task: text(st,5), status: AgentRunStatus(rawValue: text(st,6)) ?? .planned, selectedModelGroup: optionalText(st,7), budget: dec(AgentRunBudget.self, text(st,8), fallback: .default), approvalPolicy: AgentRunApprovalPolicy(rawValue: text(st,9)) ?? .askEveryTime, permissions: dec(AgentRunPermissions.self, text(st,10), fallback: .default), linkedSessionId: optionalText(st,11), errorSummary: optionalText(st,12), resultSummary: optionalText(st,13))) }
        return out
    } }

    private func insert(_ step: AgentRunStep, db: OpaquePointer?) throws { let sql = "INSERT INTO agent_run_steps (id,run_id,step_index,title,detail,reason,tools_json,expected_files_json,requires_approval,status,expected_output,failure_reason,started_at,ended_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)"; var st: OpaquePointer?; guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw error(code: 12, db: db) }; defer { sqlite3_finalize(st) }; bind(st,1,step.id); bind(st,2,step.runId); sqlite3_bind_int(st,3,Int32(step.stepIndex)); bind(st,4,step.title); bind(st,5,step.detail); bind(st,6,step.reason); bind(st,7,enc(step.tools)); bind(st,8,enc(step.expectedFiles)); sqlite3_bind_int(st,9,step.requiresApproval ? 1 : 0); bind(st,10,step.status.rawValue); bind(st,11,step.expectedOutput); bind(st,12,step.failureReason); if let d=step.startedAt { sqlite3_bind_double(st,13,d.timeIntervalSince1970) } else { sqlite3_bind_null(st,13) }; if let d=step.endedAt { sqlite3_bind_double(st,14,d.timeIntervalSince1970) } else { sqlite3_bind_null(st,14) }; guard sqlite3_step(st) == SQLITE_DONE else { throw error(code: 13, db: db) } }
    private func querySteps(runId: String) throws -> [AgentRunStep] { try rows("SELECT id,run_id,step_index,title,detail,reason,tools_json,expected_files_json,requires_approval,status,expected_output,failure_reason,started_at,ended_at FROM agent_run_steps WHERE run_id=? ORDER BY step_index", runId) { st in AgentRunStep(id: text(st,0), runId: text(st,1), stepIndex: Int(sqlite3_column_int(st,2)), title: text(st,3), detail: text(st,4), reason: text(st,5), tools: dec([String].self, text(st,6), fallback: []), expectedFiles: dec([String].self, text(st,7), fallback: []), requiresApproval: sqlite3_column_int(st,8) != 0, expectedOutput: text(st,10), status: AgentRunStepStatus(rawValue: text(st,9)) ?? .pending, failureReason: optionalText(st,11), startedAt: sqlite3_column_type(st,12) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(st,12)), endedAt: sqlite3_column_type(st,13) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(st,13))) } }
    private func queryEvents(runId: String) throws -> [AgentRunEvent] { try rows("SELECT id,run_id,step_id,created_at,kind,summary,detail FROM agent_run_events WHERE run_id=? ORDER BY created_at DESC", runId) { st in AgentRunEvent(id: text(st,0), runId: text(st,1), stepId: optionalText(st,2), createdAt: Date(timeIntervalSince1970: sqlite3_column_double(st,3)), kind: text(st,4), summary: text(st,5), detail: optionalText(st,6)) } }
    private func queryFiles(runId: String) throws -> [AgentRunFile] { try rows("SELECT id,run_id,relative_path,kind,byte_count,updated_at FROM agent_run_files WHERE run_id=? ORDER BY updated_at DESC", runId) { st in AgentRunFile(id: text(st,0), runId: text(st,1), relativePath: text(st,2), kind: text(st,3), byteCount: sqlite3_column_int64(st,4), updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(st,5))) } }
    private func rows<T>(_ sql: String, _ runId: String, map: (OpaquePointer?) -> T) throws -> [T] { try withDB { db in var st: OpaquePointer?; guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw error(code: 14, db: db) }; defer { sqlite3_finalize(st) }; bind(st,1,runId); var out: [T] = []; while sqlite3_step(st) == SQLITE_ROW { out.append(map(st)) }; return out } }
}
