import CoreEngine
import GameLog
import Testing

struct GameJournalTests {
    @Test func journalRecordsAndExportsReplay() throws {
        let journal = GameJournal()

        let before = GameState(message: "before")
        var after = before
        after.message = "after"

        journal.record(
            traceId: "trace-1",
            command: "state",
            before: before,
            after: after,
            errorCode: nil,
            errorMessage: nil
        )

        let recent = journal.recent(limit: 10)
        #expect(recent.count == 1)
        #expect(recent[0].command == "state")
        #expect(recent[0].traceId == "trace-1")

        let json = try journal.replayJSON(pretty: false)
        #expect(json.contains("trace-1"))
        #expect(json.contains("eventCount"))
    }
}
