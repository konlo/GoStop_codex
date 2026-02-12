import CoreEngine
import Foundation
import GameLog

public struct StateDiffEntry: Codable, Hashable, Sendable {
    public let key: String
    public let before: String
    public let after: String

    public init(key: String, before: String, after: String) {
        self.key = key
        self.before = before
        self.after = after
    }
}

public struct StateDiff: Codable, Hashable, Sendable {
    public let traceId: String
    public let beforeHash: String
    public let afterHash: String
    public let changes: [StateDiffEntry]

    public init(traceId: String, beforeHash: String, afterHash: String, changes: [StateDiffEntry]) {
        self.traceId = traceId
        self.beforeHash = beforeHash
        self.afterHash = afterHash
        self.changes = changes
    }
}

public struct InvariantCheckResult: Codable, Hashable, Sendable {
    public let ok: Bool
    public let violations: [InvariantViolation]

    public init(ok: Bool, violations: [InvariantViolation]) {
        self.ok = ok
        self.violations = violations
    }
}

public struct AnomalyBundle: Codable, Hashable, Sendable {
    public let runId: String
    public let rootPath: String
    public let anomalyReportPath: String
    public let checklistReportPath: String
    public let eventsPath: String
    public let stateDiffPath: String
    public let replayPath: String

    public init(
        runId: String,
        rootPath: String,
        anomalyReportPath: String,
        checklistReportPath: String,
        eventsPath: String,
        stateDiffPath: String,
        replayPath: String
    ) {
        self.runId = runId
        self.rootPath = rootPath
        self.anomalyReportPath = anomalyReportPath
        self.checklistReportPath = checklistReportPath
        self.eventsPath = eventsPath
        self.stateDiffPath = stateDiffPath
        self.replayPath = replayPath
    }
}

public final class DebugPipeline: @unchecked Sendable {
    public let runId: String
    public let rootURL: URL

    private let eventsURL: URL
    private let diffURL: URL
    private let anomalyURL: URL
    private let checklistURL: URL
    private let replayURL: URL
    private let lock = NSLock()

    public init(runId: String = UUID().uuidString.lowercased(), baseURL: URL? = nil) {
        self.runId = runId

        let defaultBase = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".artifacts/debug", isDirectory: true)
        let base = baseURL ?? defaultBase

        self.rootURL = base.appendingPathComponent(runId, isDirectory: true)
        self.eventsURL = rootURL.appendingPathComponent("events.ndjson")
        self.diffURL = rootURL.appendingPathComponent("state_diff.jsonl")
        self.anomalyURL = rootURL.appendingPathComponent("anomaly_report.md")
        self.checklistURL = rootURL.appendingPathComponent("rule_checklist_report.md")
        self.replayURL = rootURL.appendingPathComponent("replay.json")

        let fm = FileManager.default
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        fm.createFile(atPath: eventsURL.path, contents: nil)
        fm.createFile(atPath: diffURL.path, contents: nil)
        fm.createFile(atPath: anomalyURL.path, contents: nil)
        fm.createFile(atPath: checklistURL.path, contents: nil)
        fm.createFile(atPath: replayURL.path, contents: nil)
    }

    public func bundleDescription() -> AnomalyBundle {
        AnomalyBundle(
            runId: runId,
            rootPath: rootURL.path,
            anomalyReportPath: anomalyURL.path,
            checklistReportPath: checklistURL.path,
            eventsPath: eventsURL.path,
            stateDiffPath: diffURL.path,
            replayPath: replayURL.path
        )
    }

    public func recordCommand(
        traceId: String,
        command: String,
        before: GameState,
        after: GameState,
        response: APIResponseV2
    ) {
        let diff = makeDiff(traceId: traceId, before: before, after: after)

        let eventPayload: [String: String] = [
            "traceId": traceId,
            "ts": String(Int64(Date().timeIntervalSince1970 * 1000)),
            "command": command,
            "beforeHash": before.stateHash(),
            "afterHash": after.stateHash(),
            "status": response.status,
            "errorCode": response.errorCode?.rawValue ?? "",
            "error": response.error ?? "",
            "message": response.message ?? ""
        ]

        appendJSONLine(eventPayload, to: eventsURL)
        appendJSONLine(diff, to: diffURL)
    }

    public func writeReplay(_ journal: GameJournal) {
        do {
            let json = try journal.replayJSON(pretty: true)
            try json.write(to: replayURL, atomically: true, encoding: .utf8)
        } catch {
            let fallback = "{\"error\":\"\(error.localizedDescription)\"}"
            try? fallback.write(to: replayURL, atomically: true, encoding: .utf8)
        }
    }

    public func writeChecklist(requiredChecks: [String: Bool], reason: String) {
        var lines: [String] = []
        lines.append("# GoStop Rule Checklist Report")
        lines.append("Generated at: \(Date())")
        lines.append("Run ID: \(runId)")
        lines.append("Reason: \(reason)")
        lines.append("")
        lines.append("| Check ID | Required | Status |")
        lines.append("| --- | --- | --- |")

        for key in requiredChecks.keys.sorted() {
            let passed = requiredChecks[key] == true
            lines.append("| \(key) | Yes | \(passed ? "PASS" : "FAIL") |")
        }

        lines.append("")
        lines.append("Overall required checks: \(requiredChecks.values.allSatisfy { $0 } ? "PASS" : "FAIL")")

        lock.lock()
        defer { lock.unlock() }
        try? lines.joined(separator: "\n").write(to: checklistURL, atomically: true, encoding: .utf8)
    }

    public func writeAnomalyReport(issue: String, context: String, lastCommand: String?, state: GameState?) {
        var lines: [String] = []
        lines.append("# GoStop AI Anomaly Report")
        lines.append("Generated at: \(Date())")
        lines.append("Run ID: \(runId)")
        lines.append("")
        lines.append("## Issue")
        lines.append(issue)
        lines.append("")
        lines.append("## Context")
        lines.append(context)
        lines.append("")
        lines.append("## Last Command")
        lines.append(lastCommand ?? "None")
        lines.append("")
        lines.append("## Current Game State")
        if let state {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(state), let payload = String(data: data, encoding: .utf8) {
                lines.append("```json")
                lines.append(payload)
                lines.append("```")
            }
        } else {
            lines.append("None")
        }

        lock.lock()
        defer { lock.unlock() }
        try? lines.joined(separator: "\n").write(to: anomalyURL, atomically: true, encoding: .utf8)
    }

    public func invariantResult(using engine: GoStopEngine) -> InvariantCheckResult {
        let violations = engine.checkInvariants()
        return InvariantCheckResult(ok: violations.isEmpty, violations: violations)
    }

    public func diffForDebug(before: GameState, after: GameState, traceId: String) -> StateDiff {
        makeDiff(traceId: traceId, before: before, after: after)
    }

    private func makeDiff(traceId: String, before: GameState, after: GameState) -> StateDiff {
        let beforeMap = stateMap(before)
        let afterMap = stateMap(after)

        let keys = Set(beforeMap.keys).union(afterMap.keys)
        let changes = keys.sorted().compactMap { key -> StateDiffEntry? in
            let lhs = beforeMap[key] ?? "<nil>"
            let rhs = afterMap[key] ?? "<nil>"
            guard lhs != rhs else { return nil }
            return StateDiffEntry(key: key, before: lhs, after: rhs)
        }

        return StateDiff(
            traceId: traceId,
            beforeHash: before.stateHash(),
            afterHash: after.stateHash(),
            changes: changes
        )
    }

    private func stateMap(_ state: GameState) -> [String: String] {
        [
            "phase": state.gamePhase.rawValue,
            "step": state.turnStep.rawValue,
            "currentPlayerIndex": String(state.currentPlayerIndex),
            "tableCount": String(state.tableCards.count),
            "drawCount": String(state.drawPile.count),
            "userHandCount": String(state.players.first?.handCards.count ?? 0),
            "aiHandCount": String(state.players.dropFirst().first?.handCards.count ?? 0),
            "userScore": String(state.players.first?.score ?? 0),
            "aiScore": String(state.players.dropFirst().first?.score ?? 0),
            "paused": String(state.isPaused),
            "replay": String(state.isReplayMode),
            "message": state.message,
            "pendingMatchCard": state.pendingMatchCard?.id.uuidString ?? ""
        ]
    }

    private func appendJSONLine<T: Encodable>(_ payload: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        guard let data = try? encoder.encode(payload) else { return }
        lock.lock()
        defer { lock.unlock() }

        guard let handle = FileHandle(forWritingAtPath: url.path) else { return }
        handle.seekToEndOfFile()
        handle.write(data)
        handle.write(Data([0x0A]))
        try? handle.close()
    }
}
