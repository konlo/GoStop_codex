import CoreEngine
import Debugger
import Foundation
import GameLog
import Network

public protocol TestBridgeServer: AnyObject {
    func start()
    func stop()
    func handle(_ cmd: APICommandV2) -> APIResponseV2
}

public final class APIGatewayV2: @unchecked Sendable {
    public let engine: GoStopEngine
    public let journal: GameJournal
    public let debug: DebugPipeline

    private var requiredChecks: [String: Bool] = [
        "state_polling_available": false,
        "action_guard": true,
        "decision_reachability": false,
        "runtime_error_free": true
    ]

    public init(
        engine: GoStopEngine = GoStopEngine(),
        journal: GameJournal = GameJournal(),
        debug: DebugPipeline = DebugPipeline()
    ) {
        self.engine = engine
        self.journal = journal
        self.debug = debug
    }

    public var artifactRootPath: String {
        debug.bundleDescription().rootPath
    }

    public func handle(_ cmd: APICommandV2) -> APIResponseV2 {
        let started = Date()
        let traceId = cmd.requestId ?? UUID().uuidString
        let before = engine.snapshot()

        let response: APIResponseV2
        switch cmd.action {
        case "hello":
            response = makeOK(
                traceId: traceId,
                started: started,
                message: "GoStop Test Bridge V2",
                state: before
            )
        case "state":
            requiredChecks["state_polling_available"] = true
            response = makeOK(traceId: traceId, started: started, message: before.message, state: before)
        case "start":
            response = runEngine(.start, traceId: traceId, started: started)
        case "play":
            guard let cardID = cmd.cardId else {
                response = makeError(traceId: traceId, started: started, code: .missingCard, error: "Missing cardId")
                break
            }
            response = runEngine(.play(cardID), traceId: traceId, started: started)
        case "select":
            guard let tableCardID = cmd.tableCardId else {
                response = makeError(traceId: traceId, started: started, code: .invalidCardSelection, error: "Missing tableCardId")
                break
            }
            response = runEngine(.select(tableCardID), traceId: traceId, started: started)
        case "go":
            response = runEngine(.go, traceId: traceId, started: started)
        case "stop":
            response = runEngine(.stop, traceId: traceId, started: started)
        case "pause":
            response = runEngine(.pause, traceId: traceId, started: started)
        case "resume":
            response = runEngine(.resume, traceId: traceId, started: started)
        case "quit":
            response = runEngine(.quit, traceId: traceId, started: started)
        case "validateDeck":
            let report = engine.validateDeckDefinition()
            response = APIResponseV2(
                status: report.isValid ? "ok" : "error",
                message: report.isValid ? "Deck validation passed" : "Deck validation failed",
                error: report.isValid ? nil : report.errors.joined(separator: " | "),
                errorCode: report.isValid ? nil : .internalError,
                state: engine.stateDTO(),
                traceId: traceId,
                timingMs: msSince(started),
                deckValidation: report,
                recentLogs: nil,
                artifactRootPath: artifactRootPath
            )
        case "help":
            response = makeOK(
                traceId: traceId,
                started: started,
                message: [
                    "Scoring Summary:",
                    "- Bright: 3/4/5 => 2or3/4/15",
                    "- Animal 5+: +count-4",
                    "- Ribbon 5+: +count-4",
                    "- Junk 10+: +value-9",
                    "- Go multipliers: 3go x2, 4go x3, 5go x4"
                ].joined(separator: " "),
                state: engine.snapshot()
            )
        case "logs":
            response = APIResponseV2(
                status: "ok",
                message: "log bundle at \(debug.bundleDescription().rootPath)",
                error: nil,
                errorCode: nil,
                state: engine.stateDTO(),
                traceId: traceId,
                timingMs: msSince(started),
                deckValidation: nil,
                recentLogs: engine.recentDebugLogs(limit: 200),
                artifactRootPath: artifactRootPath
            )
        case "replayExport":
            debug.writeReplay(journal)
            response = makeOK(
                traceId: traceId,
                started: started,
                message: "replay exported to \(debug.bundleDescription().replayPath)",
                state: engine.snapshot()
            )
        case "debugDiff":
            let diff = debug.diffForDebug(before: before, after: engine.snapshot(), traceId: traceId)
            response = makeOK(
                traceId: traceId,
                started: started,
                message: "changed fields: \(diff.changes.count)",
                state: engine.snapshot()
            )
        default:
            response = makeError(traceId: traceId, started: started, code: .unknownAction, error: "Unknown action: \(cmd.action)")
        }

        let after = engine.snapshot()
        if after.turnStep == .decision {
            requiredChecks["decision_reachability"] = true
        }
        if response.status == "error" {
            requiredChecks["runtime_error_free"] = false
        }

        journal.record(
            traceId: traceId,
            command: cmd.action,
            before: before,
            after: after,
            errorCode: response.errorCode,
            errorMessage: response.error
        )
        debug.recordCommand(traceId: traceId, command: cmd.action, before: before, after: after, response: response)
        return response
    }

    public func finalizeDebugReports(reason: String = "session complete") {
        debug.writeReplay(journal)
        debug.writeChecklist(requiredChecks: requiredChecks, reason: reason)
    }

    private func runEngine(_ command: EngineCommand, traceId: String, started: Date) -> APIResponseV2 {
        switch engine.execute(command) {
        case let .success(state):
            return makeOK(traceId: traceId, started: started, message: state.message, state: state)
        case let .failure(error):
            requiredChecks["action_guard"] = requiredChecks["action_guard"] == true && error.code != .internalError
            return makeError(traceId: traceId, started: started, code: error.code, error: error.message)
        }
    }

    private func makeOK(traceId: String, started: Date, message: String, state: GameState) -> APIResponseV2 {
        APIResponseV2(
            status: "ok",
            message: message,
            error: nil,
            errorCode: nil,
            state: AgentStateDTO(from: state),
            traceId: traceId,
            timingMs: msSince(started),
            deckValidation: nil,
            recentLogs: nil,
            artifactRootPath: artifactRootPath
        )
    }

    private func makeError(traceId: String, started: Date, code: APIErrorCode, error: String) -> APIResponseV2 {
        APIResponseV2(
            status: "error",
            message: nil,
            error: error,
            errorCode: code,
            state: AgentStateDTO(from: engine.snapshot()),
            traceId: traceId,
            timingMs: msSince(started),
            deckValidation: nil,
            recentLogs: nil,
            artifactRootPath: artifactRootPath
        )
    }

    private func msSince(_ started: Date) -> Int {
        Int((Date().timeIntervalSince(started) * 1_000).rounded())
    }
}

public final class TestBridgeV2: @unchecked Sendable, TestBridgeServer {
    private let gateway: APIGatewayV2
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.gostop.testbridge.v2")
    private var buffers: [ObjectIdentifier: Data] = [:]

    public init(gateway: APIGatewayV2 = APIGatewayV2(), port: UInt16 = 8080) throws {
        self.gateway = gateway
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw EngineError(code: .internalError, message: "Invalid port: \(port)")
        }
        self.listener = try NWListener(using: .tcp, on: nwPort)

        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                print("TestBridgeV2 ready on port \(port)")
            case let .failed(error):
                print("TestBridgeV2 failed: \(error)")
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }
    }

    public func start() {
        listener.start(queue: queue)
    }

    public func stop() {
        gateway.finalizeDebugReports(reason: "bridge stopped")
        listener.cancel()
    }

    public func handle(_ cmd: APICommandV2) -> APIResponseV2 {
        gateway.handle(cmd)
    }

    private func handleConnection(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        buffers[key] = Data()
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            let key = ObjectIdentifier(connection)

            if let data, !data.isEmpty {
                var buffer = self.buffers[key] ?? Data()
                buffer.append(data)

                let delimiter = Data([0x0A])
                while let range = buffer.range(of: delimiter) {
                    let packet = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
                    buffer.removeSubrange(buffer.startIndex...range.lowerBound)
                    if packet.isEmpty {
                        continue
                    }
                    self.process(packet: packet, on: connection)
                }

                self.buffers[key] = buffer
            }

            if complete || error != nil {
                self.buffers.removeValue(forKey: key)
                connection.cancel()
                return
            }

            self.receive(on: connection)
        }
    }

    private func process(packet: Data, on connection: NWConnection) {
        let response: APIResponseV2
        do {
            let cmd = try JSONDecoder().decode(APICommandV2.self, from: packet)
            response = gateway.handle(cmd)
        } catch {
            response = APIResponseV2(
                status: "error",
                message: nil,
                error: "Invalid JSON: \(error.localizedDescription)",
                errorCode: .internalError,
                state: AgentStateDTO(from: gateway.engine.snapshot()),
                traceId: UUID().uuidString,
                timingMs: 0,
                deckValidation: nil,
                recentLogs: nil,
                artifactRootPath: gateway.artifactRootPath
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard var data = try? encoder.encode(response) else { return }
        data.append(0x0A)

        connection.send(content: data, completion: .contentProcessed { error in
            if let error {
                print("send error: \(error)")
            }
        })
    }
}
