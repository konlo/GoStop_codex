import CoreEngine
import Foundation

public struct JournalEvent: Codable, Hashable, Sendable {
    public let id: UUID
    public let ts: Int64
    public let traceId: String
    public let command: String
    public let beforeHash: String
    public let afterHash: String
    public let errorCode: APIErrorCode?
    public let errorMessage: String?
    public let state: AgentStateDTO

    public init(
        id: UUID = UUID(),
        ts: Int64,
        traceId: String,
        command: String,
        beforeHash: String,
        afterHash: String,
        errorCode: APIErrorCode?,
        errorMessage: String?,
        state: AgentStateDTO
    ) {
        self.id = id
        self.ts = ts
        self.traceId = traceId
        self.command = command
        self.beforeHash = beforeHash
        self.afterHash = afterHash
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.state = state
    }
}

public struct ReplaySnapshot: Codable, Hashable, Sendable {
    public let exportedAt: Int64
    public let eventCount: Int
    public let events: [JournalEvent]

    public init(exportedAt: Int64, eventCount: Int, events: [JournalEvent]) {
        self.exportedAt = exportedAt
        self.eventCount = eventCount
        self.events = events
    }
}

public final class GameJournal: @unchecked Sendable {
    private var events: [JournalEvent] = []
    private let lock = NSLock()

    public init() {}

    public func record(
        traceId: String,
        command: String,
        before: GameState,
        after: GameState,
        errorCode: APIErrorCode? = nil,
        errorMessage: String? = nil
    ) {
        let event = JournalEvent(
            ts: Int64(Date().timeIntervalSince1970 * 1_000),
            traceId: traceId,
            command: command,
            beforeHash: before.stateHash(),
            afterHash: after.stateHash(),
            errorCode: errorCode,
            errorMessage: errorMessage,
            state: AgentStateDTO(from: after)
        )

        lock.lock()
        events.append(event)
        if events.count > 20_000 {
            events.removeFirst(events.count - 20_000)
        }
        lock.unlock()
    }

    public func recent(limit: Int = 200) -> [JournalEvent] {
        lock.lock()
        defer { lock.unlock() }
        guard limit > 0 else { return [] }
        if events.count <= limit {
            return events
        }
        return Array(events.suffix(limit))
    }

    public func replaySnapshot() -> ReplaySnapshot {
        lock.lock()
        let copied = events
        lock.unlock()

        return ReplaySnapshot(
            exportedAt: Int64(Date().timeIntervalSince1970 * 1_000),
            eventCount: copied.count,
            events: copied
        )
    }

    public func replayJSON(pretty: Bool = true) throws -> String {
        let encoder = JSONEncoder()
        if pretty {
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        } else {
            encoder.outputFormatting = [.sortedKeys]
        }
        let data = try encoder.encode(replaySnapshot())
        return String(decoding: data, as: UTF8.self)
    }
}
