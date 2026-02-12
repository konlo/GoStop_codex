import CoreEngine
import Debugger
import Foundation
import GameLog
import Testing

struct DebugPipelineTests {
    @Test func stateDiffAndArtifactFiles() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("gostop-debug-tests", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let pipeline = DebugPipeline(runId: "unit-test-run", baseURL: base)
        let journal = GameJournal()

        let before = GameState(message: "before")
        var after = before
        after.message = "after"
        after.turn = 1

        let response = APIResponseV2(
            status: "ok",
            message: "changed",
            error: nil,
            errorCode: nil,
            state: AgentStateDTO(from: after),
            traceId: "trace-1",
            timingMs: 1,
            deckValidation: nil,
            recentLogs: nil
        )

        pipeline.recordCommand(traceId: "trace-1", command: "state", before: before, after: after, response: response)
        journal.record(traceId: "trace-1", command: "state", before: before, after: after)
        pipeline.writeReplay(journal)
        pipeline.writeChecklist(requiredChecks: ["runtime_error_free": true], reason: "unit")
        pipeline.writeAnomalyReport(issue: "none", context: "unit", lastCommand: "state", state: after)

        let bundle = pipeline.bundleDescription()

        #expect(FileManager.default.fileExists(atPath: bundle.eventsPath))
        #expect(FileManager.default.fileExists(atPath: bundle.stateDiffPath))
        #expect(FileManager.default.fileExists(atPath: bundle.replayPath))
        #expect(FileManager.default.fileExists(atPath: bundle.checklistReportPath))
        #expect(FileManager.default.fileExists(atPath: bundle.anomalyReportPath))

        let diff = pipeline.diffForDebug(before: before, after: after, traceId: "trace-2")
        #expect(!diff.changes.isEmpty)
    }
}
