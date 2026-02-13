import CoreEngine
import Debugger
import Foundation
import GameLog

#if canImport(Darwin)
import Darwin
#endif

public enum AgentTransport: String, Codable, CaseIterable, Sendable {
    case inProcess = "in-process"
    case socket
}

public struct AgentRunConfig: Codable, Hashable, Sendable {
    public let mode: AgentTransport
    public let rounds: Int
    public let pollIntervalMs: Int
    public let stepTimeoutMs: Int
    public let seedBase: UInt64?
    public let host: String
    public let port: UInt16
    public let stopOnFailure: Bool
    public let runID: String
    public let artifactBasePath: String?
    public let manageSocketBridge: Bool
    public let watch: Bool

    public init(
        mode: AgentTransport = .inProcess,
        rounds: Int = 100,
        pollIntervalMs: Int = 250,
        stepTimeoutMs: Int = 12_000,
        seedBase: UInt64? = nil,
        host: String = "127.0.0.1",
        port: UInt16 = 8080,
        stopOnFailure: Bool = true,
        runID: String = UUID().uuidString.lowercased(),
        artifactBasePath: String? = nil,
        manageSocketBridge: Bool = true,
        watch: Bool = false
    ) {
        self.mode = mode
        self.rounds = max(1, rounds)
        self.pollIntervalMs = max(10, pollIntervalMs)
        self.stepTimeoutMs = max(1_000, stepTimeoutMs)
        self.seedBase = seedBase
        self.host = host
        self.port = port
        self.stopOnFailure = stopOnFailure
        self.runID = runID
        self.artifactBasePath = artifactBasePath
        self.manageSocketBridge = manageSocketBridge
        self.watch = watch
    }
}

public struct AgentFailureContext: Codable, Hashable, Sendable {
    public let issue: String
    public let context: String
    public let lastAction: String?
    public let lastResponse: String?
    public let stateSummary: String?

    public init(
        issue: String,
        context: String,
        lastAction: String?,
        lastResponse: String?,
        stateSummary: String?
    ) {
        self.issue = issue
        self.context = context
        self.lastAction = lastAction
        self.lastResponse = lastResponse
        self.stateSummary = stateSummary
    }
}

public struct AgentRunResult: Codable, Hashable, Sendable {
    public let success: Bool
    public let mode: AgentTransport
    public let roundsRequested: Int
    public let roundsCompleted: Int
    public let checks: [String: Bool]
    public let runID: String
    public let artifactRootPath: String?
    public let startedAtMs: Int64
    public let finishedAtMs: Int64
    public let failure: AgentFailureContext?

    public init(
        success: Bool,
        mode: AgentTransport,
        roundsRequested: Int,
        roundsCompleted: Int,
        checks: [String: Bool],
        runID: String,
        artifactRootPath: String?,
        startedAtMs: Int64,
        finishedAtMs: Int64,
        failure: AgentFailureContext?
    ) {
        self.success = success
        self.mode = mode
        self.roundsRequested = roundsRequested
        self.roundsCompleted = roundsCompleted
        self.checks = checks
        self.runID = runID
        self.artifactRootPath = artifactRootPath
        self.startedAtMs = startedAtMs
        self.finishedAtMs = finishedAtMs
        self.failure = failure
    }
}

private protocol AgentCommandClient: AnyObject {
    var artifactRootPath: String? { get }
    func request(_ command: APICommandV2) throws -> APIResponseV2
    func close()
}

private final class InProcessCommandClient: AgentCommandClient {
    private let gateway: APIGatewayV2

    init(gateway: APIGatewayV2) {
        self.gateway = gateway
    }

    var artifactRootPath: String? {
        gateway.artifactRootPath
    }

    func request(_ command: APICommandV2) throws -> APIResponseV2 {
        gateway.handle(command)
    }

    func close() {}
}

private enum SocketClientError: Error {
    case resolve(String)
    case connect(String)
    case send(String)
    case receive(String)
}

private final class SocketCommandClient: AgentCommandClient {
    private let host: String
    private let port: UInt16
    private let timeoutMs: Int
    private var socketFD: Int32 = -1
    private var readBuffer = Data()

    var artifactRootPath: String?

    init(host: String, port: UInt16, timeoutMs: Int = 2_000) throws {
        self.host = host
        self.port = port
        self.timeoutMs = timeoutMs
        try connect()
    }

    deinit {
        close()
    }

    func close() {
        if socketFD >= 0 {
            _ = Darwin.close(socketFD)
            socketFD = -1
        }
    }

    func request(_ command: APICommandV2) throws -> APIResponseV2 {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        var payload = try encoder.encode(command)
        payload.append(0x0A)
        try sendAll(payload)
        let response = try receiveResponse()
        if let path = response.artifactRootPath, !path.isEmpty {
            artifactRootPath = path
        }
        return response
    }

    private func connect() throws {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICSERV
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var info: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, String(port), &hints, &info)
        guard status == 0, let first = info else {
            throw SocketClientError.resolve(String(cString: gai_strerror(status)))
        }
        defer { freeaddrinfo(first) }

        var pointer: UnsafeMutablePointer<addrinfo>? = first
        while let current = pointer {
            let fd = socket(current.pointee.ai_family, current.pointee.ai_socktype, current.pointee.ai_protocol)
            if fd >= 0 {
                if Darwin.connect(fd, current.pointee.ai_addr, current.pointee.ai_addrlen) == 0 {
                    socketFD = fd
                    configureTimeouts(fd: fd)
                    return
                }
                _ = Darwin.close(fd)
            }
            pointer = current.pointee.ai_next
        }

        throw SocketClientError.connect("Unable to connect to \(host):\(port)")
    }

    private func configureTimeouts(fd: Int32) {
        var timeout = timeval(
            tv_sec: timeoutMs / 1_000,
            tv_usec: Int32((timeoutMs % 1_000) * 1_000)
        )

        withUnsafePointer(to: &timeout) { ptr in
            _ = ptr.withMemoryRebound(to: UInt8.self, capacity: MemoryLayout<timeval>.size) { rebound in
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, rebound, socklen_t(MemoryLayout<timeval>.size))
            }
        }

        withUnsafePointer(to: &timeout) { ptr in
            _ = ptr.withMemoryRebound(to: UInt8.self, capacity: MemoryLayout<timeval>.size) { rebound in
                setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, rebound, socklen_t(MemoryLayout<timeval>.size))
            }
        }
    }

    private func sendAll(_ payload: Data) throws {
        guard socketFD >= 0 else {
            throw SocketClientError.send("Socket is not connected")
        }

        try payload.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else {
                throw SocketClientError.send("Payload buffer is empty")
            }

            var sent = 0
            while sent < payload.count {
                let wrote = Darwin.send(socketFD, base.advanced(by: sent), payload.count - sent, 0)
                if wrote <= 0 {
                    throw SocketClientError.send(String(cString: strerror(errno)))
                }
                sent += wrote
            }
        }
    }

    private func receiveResponse() throws -> APIResponseV2 {
        let decoder = JSONDecoder()

        while true {
            if let index = readBuffer.firstIndex(of: 0x0A) {
                let packet = readBuffer.subdata(in: readBuffer.startIndex..<index)
                readBuffer.removeSubrange(readBuffer.startIndex...index)
                if packet.isEmpty {
                    continue
                }
                return try decoder.decode(APIResponseV2.self, from: packet)
            }

            var chunk = [UInt8](repeating: 0, count: 65_536)
            let count = Darwin.recv(socketFD, &chunk, chunk.count, 0)
            if count == 0 {
                throw SocketClientError.receive("Socket closed by peer")
            }
            if count < 0 {
                if errno == EWOULDBLOCK || errno == EAGAIN {
                    throw SocketClientError.receive("Socket read timeout")
                }
                throw SocketClientError.receive(String(cString: strerror(errno)))
            }

            readBuffer.append(chunk, count: count)
        }
    }
}

private struct AgentSession {
    let gateway: APIGatewayV2?
    let bridge: TestBridgeV2?
    let client: AgentCommandClient
}

public final class GoStopTestAgentV3 {
    private let config: AgentRunConfig
    private var checks: [String: Bool]

    private var requestSequence: Int = 0
    private var lastAction: String?
    private var lastResponseText: String?
    private var discoveredArtifactRootPath: String?
    private var lastWatchSignature: String?

    private static let defaultChecks: [String: Bool] = [
        "state_polling_available": false,
        "action_guard": true,
        "decision_reachability": false,
        "runtime_error_free": true
    ]

    public init(config: AgentRunConfig = AgentRunConfig()) {
        self.config = config
        self.checks = Self.defaultChecks
    }

    public func run() -> AgentRunResult {
        checks = Self.defaultChecks
        lastWatchSignature = nil
        let startedAtMs = Self.nowMs()

        var roundsCompleted = 0
        var failure: AgentFailureContext?
        var session: AgentSession?

        do {
            session = try makeSession()
            discoveredArtifactRootPath = discoveredArtifactRootPath ?? session?.client.artifactRootPath

            for round in 1...config.rounds {
                emitWatch("round \(round)/\(config.rounds) begin")
                if let roundFailure = playRound(roundIndex: round, client: session!.client) {
                    failure = roundFailure
                    if config.stopOnFailure {
                        break
                    }
                } else {
                    roundsCompleted += 1
                    emitWatch("round \(round)/\(config.rounds) complete")
                }
            }
        } catch {
            checks["runtime_error_free"] = false
            failure = makeFailure(
                issue: "Initialization Error",
                context: error.localizedDescription,
                response: nil,
                state: nil
            )
        }

        let preChecklistSuccess = failure == nil
            && roundsCompleted == config.rounds
            && checks.values.allSatisfy { $0 }
        if !preChecklistSuccess, failure == nil {
            let failed = checks
                .sorted(by: { $0.key < $1.key })
                .filter { !$0.value }
                .map(\.key)
            failure = makeFailure(
                issue: "Checklist Failure",
                context: "Failed checks: \(failed.joined(separator: ", "))",
                response: nil,
                state: nil
            )
        }

        let finalSuccess = preChecklistSuccess && failure == nil

        if let session {
            finalize(
                session: session,
                reason: finalSuccess ? "completed" : "failed",
                failure: failure
            )
            teardown(session: session)
        }

        let finishedAtMs = Self.nowMs()
        return AgentRunResult(
            success: finalSuccess,
            mode: config.mode,
            roundsRequested: config.rounds,
            roundsCompleted: roundsCompleted,
            checks: checks,
            runID: config.runID,
            artifactRootPath: discoveredArtifactRootPath,
            startedAtMs: startedAtMs,
            finishedAtMs: finishedAtMs,
            failure: failure
        )
    }

    private func makeSession() throws -> AgentSession {
        let artifactBaseURL = resolveArtifactBaseURL()
        let seed = config.seedBase ?? UInt64(Date().timeIntervalSince1970)
        let gateway = APIGatewayV2(
            engine: GoStopEngine(seed: seed),
            journal: GameJournal(),
            debug: DebugPipeline(runId: config.runID, baseURL: artifactBaseURL)
        )

        switch config.mode {
        case .inProcess:
            let client = InProcessCommandClient(gateway: gateway)
            discoveredArtifactRootPath = gateway.artifactRootPath
            return AgentSession(gateway: gateway, bridge: nil, client: client)

        case .socket:
            if config.manageSocketBridge {
                let bridge = try TestBridgeV2(gateway: gateway, port: config.port)
                bridge.start()
                usleep(120_000)
                let client = try SocketCommandClient(host: config.host, port: config.port)
                discoveredArtifactRootPath = gateway.artifactRootPath
                return AgentSession(gateway: gateway, bridge: bridge, client: client)
            } else {
                let client = try SocketCommandClient(host: config.host, port: config.port)
                discoveredArtifactRootPath = client.artifactRootPath
                return AgentSession(gateway: nil, bridge: nil, client: client)
            }
        }
    }

    private func teardown(session: AgentSession) {
        session.client.close()
        session.bridge?.stop()
    }

    private func finalize(session: AgentSession, reason: String, failure: AgentFailureContext?) {
        guard let gateway = session.gateway else {
            if let failure {
                writeFallbackAnomalyReport(failure: failure)
            }
            return
        }

        gateway.debug.writeReplay(gateway.journal)
        gateway.debug.writeChecklist(requiredChecks: checks, reason: reason)

        if let failure {
            gateway.debug.writeAnomalyReport(
                issue: failure.issue,
                context: failure.context,
                lastCommand: failure.lastAction,
                state: gateway.engine.snapshot()
            )
        }

        discoveredArtifactRootPath = gateway.artifactRootPath
    }

    private func writeFallbackAnomalyReport(failure: AgentFailureContext) {
        guard let artifactRootPath = discoveredArtifactRootPath else { return }
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: artifactRootPath, isDirectory: true)
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)

        let reportURL = rootURL.appendingPathComponent("anomaly_report.md")
        var lines: [String] = []
        lines.append("# GoStop AI Anomaly Report")
        lines.append("Run ID: \(config.runID)")
        lines.append("")
        lines.append("## Issue")
        lines.append(failure.issue)
        lines.append("")
        lines.append("## Context")
        lines.append(failure.context)
        lines.append("")
        lines.append("## Last Action")
        lines.append(failure.lastAction ?? "None")
        lines.append("")
        lines.append("## Last Response")
        lines.append(failure.lastResponse ?? "None")
        lines.append("")
        lines.append("## State Summary")
        lines.append(failure.stateSummary ?? "None")
        try? lines.joined(separator: "\n").write(to: reportURL, atomically: true, encoding: .utf8)
    }

    private func resolveArtifactBaseURL() -> URL {
        if let explicit = config.artifactBasePath, !explicit.isEmpty {
            return URL(fileURLWithPath: explicit, isDirectory: true)
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        return cwd.appendingPathComponent(".artifacts/debug", isDirectory: true)
    }

    private func playRound(roundIndex: Int, client: AgentCommandClient) -> AgentFailureContext? {
        guard let stateResponse = request(action: "state", client: client) else {
            return makeFailure(issue: "State Polling Error", context: "No response from state action", response: nil, state: nil)
        }
        checks["state_polling_available"] = true
        guard let initialState = stateResponse.state else {
            checks["runtime_error_free"] = false
            return makeFailure(
                issue: "State Polling Error",
                context: "Missing state payload",
                response: stateResponse,
                state: nil
            )
        }

        var state = initialState
        if let recovered = recoverState(state, client: client) {
            state = recovered
        } else {
            return makeFailure(
                issue: "Recovery Error",
                context: "Unable to recover to playable state",
                response: nil,
                state: state
            )
        }

        var stuckStep: String?
        var stuckSince = Date()
        var guardCounter = 0

        while guardCounter < 20_000 {
            guardCounter += 1
            usleep(useconds_t(config.pollIntervalMs * 1_000))

            guard let pollResponse = request(action: "state", client: client),
                  let polledState = pollResponse.state
            else {
                return makeFailure(
                    issue: "State Polling Error",
                    context: "No state response during round \(roundIndex)",
                    response: nil,
                    state: state
                )
            }
            state = polledState
            emitWatchState(round: roundIndex, state: state)

            if state.gamePhase == GamePhase.gameOver.rawValue {
                return nil
            }

            if state.isPaused || state.isReplayMode || state.gamePhase == GamePhase.setup.rawValue {
                guard let recoveredState = recoverState(state, client: client) else {
                    return makeFailure(
                        issue: "Recovery Error",
                        context: "Recovery flow failed in round \(roundIndex)",
                        response: nil,
                        state: state
                    )
                }
                state = recoveredState
                continue
            }

            if state.turnStep == TurnStep.decision.rawValue {
                checks["decision_reachability"] = true
            }

            if state.currentPlayerIndex != PlayerID.user.rawValue {
                stuckStep = nil
                continue
            }

            if stuckStep != state.turnStep {
                stuckStep = state.turnStep
                stuckSince = Date()
            } else if Date().timeIntervalSince(stuckSince) * 1_000 > Double(config.stepTimeoutMs) {
                checks["runtime_error_free"] = false
                return makeFailure(
                    issue: "Stuck State",
                    context: "step=\(state.turnStep) did not change for \(config.stepTimeoutMs)ms",
                    response: nil,
                    state: state
                )
            }

            switch state.turnStep {
            case TurnStep.selectHandCard.rawValue:
                guard let card = state.players.first?.handCards.first else {
                    checks["runtime_error_free"] = false
                    return makeFailure(
                        issue: "Logic Error",
                        context: "selectHandCard with empty user hand",
                        response: nil,
                        state: state
                    )
                }
                guard request(action: "play", cardId: card.id, client: client) != nil else {
                    return makeFailure(issue: "Action Error", context: "play request failed", response: nil, state: state)
                }

            case TurnStep.matchHandCard.rawValue, TurnStep.matchDrawnCard.rawValue:
                guard let pending = state.pendingMatchCard else {
                    checks["runtime_error_free"] = false
                    return makeFailure(
                        issue: "Logic Error",
                        context: "\(state.turnStep) with nil pendingMatchCard",
                        response: nil,
                        state: state
                    )
                }
                guard let tableCard = state.tableCards.first(where: { $0.month == pending.month }) else {
                    checks["runtime_error_free"] = false
                    return makeFailure(
                        issue: "Logic Error",
                        context: "\(state.turnStep) without matching table card for month \(pending.month)",
                        response: nil,
                        state: state
                    )
                }
                guard request(action: "select", tableCardId: tableCard.id, client: client) != nil else {
                    return makeFailure(issue: "Action Error", context: "select request failed", response: nil, state: state)
                }

            case TurnStep.decision.rawValue:
                checks["decision_reachability"] = true
                guard request(action: "stop", client: client) != nil else {
                    return makeFailure(issue: "Action Error", context: "stop request failed", response: nil, state: state)
                }

            default:
                continue
            }
        }

        checks["runtime_error_free"] = false
        return makeFailure(
            issue: "Safety Limit",
            context: "Round \(roundIndex) exceeded action loop guard",
            response: nil,
            state: state
        )
    }

    private func recoverState(_ current: AgentStateDTO, client: AgentCommandClient) -> AgentStateDTO? {
        var state = current
        for _ in 0..<8 {
            var progressed = false

            if state.isReplayMode {
                guard let response = request(action: "quit", client: client), let nextState = response.state else {
                    return nil
                }
                state = nextState
                progressed = true
            }

            if state.isPaused {
                guard let response = request(action: "resume", client: client), let nextState = response.state else {
                    return nil
                }
                state = nextState
                progressed = true
            }

            if state.gamePhase == GamePhase.setup.rawValue || state.gamePhase == GamePhase.gameOver.rawValue {
                guard let response = request(action: "start", client: client), let nextState = response.state else {
                    return nil
                }
                state = nextState
                progressed = true
            }

            if !progressed {
                return state
            }
        }
        return nil
    }

    private func request(
        action: String,
        cardId: UUID? = nil,
        tableCardId: UUID? = nil,
        client: AgentCommandClient
    ) -> APIResponseV2? {
        requestSequence += 1
        lastAction = action
        let command = APICommandV2(
            action: action,
            requestId: "agent-\(config.runID)-\(requestSequence)",
            cardId: cardId,
            tableCardId: tableCardId
        )

        do {
            let response = try client.request(command)
            if let artifactRootPath = response.artifactRootPath, !artifactRootPath.isEmpty {
                discoveredArtifactRootPath = artifactRootPath
            } else if let discovered = client.artifactRootPath {
                discoveredArtifactRootPath = discovered
            }
            lastResponseText = compactJSONString(response)

            if response.status == "error" {
                checks["runtime_error_free"] = false
                checks["action_guard"] = checks["action_guard"] == true && response.errorCode != .internalError
                emitWatchAction(action: action, response: response, isError: true)
                return nil
            }

            emitWatchAction(action: action, response: response, isError: false)
            return response
        } catch {
            checks["runtime_error_free"] = false
            lastResponseText = "{\"error\":\"\(error.localizedDescription)\"}"
            emitWatch("action=\(action) transport_error=\(error.localizedDescription)")
            return nil
        }
    }

    private func emitWatchAction(action: String, response: APIResponseV2, isError: Bool) {
        guard config.watch, action != "state" else { return }

        var parts: [String] = [
            "action=\(action)",
            "status=\(isError ? "error" : "ok")"
        ]
        if let state = response.state {
            let actor = state.currentPlayerIndex == PlayerID.user.rawValue ? "YOU" : "AI"
            parts.append("phase=\(state.gamePhase)")
            parts.append("step=\(state.turnStep)")
            parts.append("actor=\(actor)")
            parts.append("msg=\(state.message)")
        } else if let message = response.message {
            parts.append("msg=\(message)")
        } else if let error = response.error {
            parts.append("error=\(error)")
        }
        emitWatch(parts.joined(separator: " "))
    }

    private func emitWatchState(round: Int, state: AgentStateDTO) {
        guard config.watch else { return }
        let actor = state.currentPlayerIndex == PlayerID.user.rawValue ? "YOU" : "AI"
        let signature = "\(round)|\(state.gamePhase)|\(state.turnStep)|\(actor)|\(state.message)"
        guard signature != lastWatchSignature else { return }
        lastWatchSignature = signature
        emitWatch(
            "round=\(round) phase=\(state.gamePhase) step=\(state.turnStep) actor=\(actor) userHand=\(state.players.first?.handCards.count ?? 0) aiHand=\(state.players.dropFirst().first?.handCards.count ?? 0) table=\(state.tableCards.count) draw=\(state.drawPile.count) msg=\(state.message)"
        )
    }

    private func emitWatch(_ text: String) {
        guard config.watch else { return }
        print("[watch] \(text)")
    }

    private func compactJSONString<T: Encodable>(_ payload: T) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func makeFailure(
        issue: String,
        context: String,
        response: APIResponseV2?,
        state: AgentStateDTO?
    ) -> AgentFailureContext {
        let summary = summarize(state: state ?? response?.state)
        let fallbackResponse = APIResponseV2(
            status: "error",
            message: nil,
            error: context,
            errorCode: .internalError,
            state: state,
            traceId: "agent-failure",
            timingMs: 0,
            deckValidation: nil,
            recentLogs: nil,
            artifactRootPath: discoveredArtifactRootPath
        )
        let responseText = lastResponseText
            ?? response.flatMap { compactJSONString($0) }
            ?? compactJSONString(fallbackResponse)

        return AgentFailureContext(
            issue: issue,
            context: context,
            lastAction: lastAction,
            lastResponse: responseText,
            stateSummary: summary
        )
    }

    private func summarize(state: AgentStateDTO?) -> String? {
        guard let state else { return nil }
        return [
            "phase=\(state.gamePhase)",
            "step=\(state.turnStep)",
            "player=\(state.currentPlayerIndex)",
            "paused=\(state.isPaused)",
            "replay=\(state.isReplayMode)",
            "table=\(state.tableCards.count)",
            "draw=\(state.drawPile.count)",
            "userHand=\(state.players.first?.handCards.count ?? 0)",
            "aiHand=\(state.players.dropFirst().first?.handCards.count ?? 0)"
        ].joined(separator: " ")
    }

    private static func nowMs() -> Int64 {
        Int64((Date().timeIntervalSince1970 * 1_000).rounded())
    }
}
