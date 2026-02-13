import CoreEngine
import Darwin
import Foundation
import SwiftUI

public struct BridgeSyncConfig: Sendable {
    public let host: String
    public let port: UInt16
    public let pollIntervalMs: UInt64
    public let timeoutMs: Int

    public init(
        host: String = "127.0.0.1",
        port: UInt16 = 8080,
        pollIntervalMs: UInt64 = 120,
        timeoutMs: Int = 1_200
    ) {
        self.host = host
        self.port = port
        self.pollIntervalMs = max(20, pollIntervalMs)
        self.timeoutMs = max(250, timeoutMs)
    }

    public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> BridgeSyncConfig {
        let host = environment["GOSTOP_BRIDGE_HOST"]?.nonEmpty ?? "127.0.0.1"
        let port = UInt16(environment["GOSTOP_BRIDGE_PORT"] ?? "") ?? 8080
        let poll = UInt64(environment["GOSTOP_BRIDGE_POLL_MS"] ?? "") ?? 120
        let timeout = Int(environment["GOSTOP_BRIDGE_TIMEOUT_MS"] ?? "") ?? 1_200
        return BridgeSyncConfig(host: host, port: port, pollIntervalMs: poll, timeoutMs: timeout)
    }
}

public struct BridgeSyncedGameRootView: View {
    @StateObject private var viewModel: GoStopViewModel
    @StateObject private var coordinator: BridgeSyncCoordinator
    private let allowLocalInput: Bool

    public init(
        config: BridgeSyncConfig = BridgeSyncConfig(),
        allowLocalInput: Bool = false
    ) {
        let vm = GoStopViewModel()
        _viewModel = StateObject(wrappedValue: vm)
        _coordinator = StateObject(wrappedValue: BridgeSyncCoordinator(config: config))
        self.allowLocalInput = allowLocalInput
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            GameRootView(viewModel: viewModel)
                .allowsHitTesting(allowLocalInput)

            Text(coordinator.statusText)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    coordinator.isConnected
                        ? Color(red: 0.08, green: 0.42, blue: 0.24).opacity(0.88)
                        : Color.black.opacity(0.72),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                )
                .padding(12)
                .accessibilityIdentifier("gostop.bridge.status")
        }
        .task {
            coordinator.start(viewModel: viewModel)
        }
        .onDisappear {
            coordinator.stop()
        }
    }
}

@MainActor
private final class BridgeSyncCoordinator: ObservableObject {
    @Published var isConnected = false
    @Published var statusText = "External bridge: waiting"

    private let config: BridgeSyncConfig
    private var loopTask: Task<Void, Never>?
    private var failureCount = 0

    init(config: BridgeSyncConfig) {
        self.config = config
    }

    func start(viewModel: GoStopViewModel) {
        guard loopTask == nil else { return }

        loopTask = Task.detached(priority: .userInitiated) { [config, weak self] in
            while !Task.isCancelled {
                do {
                    let polled = try BridgeSocketClient.fetchState(config: config)
                    await viewModel.applyExternalState(polled.state, animated: true)
                    await self?.markConnected(message: polled.message)
                } catch {
                    await self?.markDisconnected(error: error)
                }

                let sleepNs = config.pollIntervalMs * 1_000_000
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
        isConnected = false
        statusText = "External bridge: stopped"
        failureCount = 0
    }

    private func markConnected(message: String?) {
        failureCount = 0
        isConnected = true
        statusText = "External bridge: connected"
        if let message, !message.isEmpty {
            statusText = "External bridge: \(message)"
        }
    }

    private func markDisconnected(error: Error) {
        failureCount += 1
        isConnected = false

        if failureCount <= 2 {
            statusText = "External bridge: reconnecting"
            return
        }

        if let socketError = error as? BridgeSocketError {
            statusText = "External bridge: \(socketError.shortLabel)"
        } else {
            statusText = "External bridge: unavailable"
        }
    }
}

private struct BridgePollResult {
    let state: GameState
    let message: String?
}

private enum BridgeSocketError: Error {
    case resolve(String)
    case connect(String)
    case send(String)
    case receive(String)
    case decode(String)
    case bridge(String)

    var shortLabel: String {
        switch self {
        case .resolve:
            return "resolve failed"
        case .connect:
            return "connect failed"
        case .send:
            return "send failed"
        case .receive:
            return "receive failed"
        case .decode:
            return "decode failed"
        case .bridge:
            return "bridge error"
        }
    }
}

private enum BridgeSocketClient {
    static func fetchState(config: BridgeSyncConfig) throws -> BridgePollResult {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICSERV
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var info: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(config.host, String(config.port), &hints, &info)
        guard status == 0, let first = info else {
            throw BridgeSocketError.resolve(String(cString: gai_strerror(status)))
        }
        defer { freeaddrinfo(first) }

        var socketFD: Int32 = -1
        var pointer: UnsafeMutablePointer<addrinfo>? = first
        while let current = pointer {
            let fd = socket(current.pointee.ai_family, current.pointee.ai_socktype, current.pointee.ai_protocol)
            if fd >= 0 {
                if Darwin.connect(fd, current.pointee.ai_addr, current.pointee.ai_addrlen) == 0 {
                    socketFD = fd
                    configureTimeouts(fd: fd, timeoutMs: config.timeoutMs)
                    break
                }
                _ = Darwin.close(fd)
            }
            pointer = current.pointee.ai_next
        }

        guard socketFD >= 0 else {
            throw BridgeSocketError.connect("Unable to connect to \(config.host):\(config.port)")
        }
        defer { _ = Darwin.close(socketFD) }

        let command = APICommandV2(action: "state", requestId: UUID().uuidString)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var payload = try encoder.encode(command)
        payload.append(0x0A)
        try sendAll(fd: socketFD, payload: payload)

        let packet = try receivePacket(fd: socketFD)
        let response: APIResponseV2
        do {
            response = try JSONDecoder().decode(APIResponseV2.self, from: packet)
        } catch {
            throw BridgeSocketError.decode(error.localizedDescription)
        }

        if response.status != "ok" {
            throw BridgeSocketError.bridge(response.error ?? response.message ?? "unknown")
        }
        guard let dto = response.state else {
            throw BridgeSocketError.decode("missing state payload")
        }

        return BridgePollResult(
            state: GameState(agentState: dto),
            message: response.message
        )
    }

    private static func configureTimeouts(fd: Int32, timeoutMs: Int) {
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

    private static func sendAll(fd: Int32, payload: Data) throws {
        try payload.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else {
                throw BridgeSocketError.send("empty payload")
            }

            var sent = 0
            while sent < payload.count {
                let wrote = Darwin.send(fd, base.advanced(by: sent), payload.count - sent, 0)
                if wrote <= 0 {
                    throw BridgeSocketError.send(String(cString: strerror(errno)))
                }
                sent += wrote
            }
        }
    }

    private static func receivePacket(fd: Int32) throws -> Data {
        var buffer = Data()
        while true {
            if let index = buffer.firstIndex(of: 0x0A) {
                return buffer.subdata(in: buffer.startIndex..<index)
            }

            var chunk = [UInt8](repeating: 0, count: 65_536)
            let count = Darwin.recv(fd, &chunk, chunk.count, 0)
            if count == 0 {
                throw BridgeSocketError.receive("socket closed")
            }
            if count < 0 {
                if errno == EWOULDBLOCK || errno == EAGAIN {
                    throw BridgeSocketError.receive("timeout")
                }
                throw BridgeSocketError.receive(String(cString: strerror(errno)))
            }
            buffer.append(chunk, count: count)
        }
    }
}

private extension GameState {
    init(agentState: AgentStateDTO) {
        let gamePhase = GamePhase(rawValue: agentState.gamePhase) ?? .setup
        let turnStep = TurnStep(rawValue: agentState.turnStep) ?? .selectHandCard

        let userPlayer = agentState.players.first(where: { $0.id == PlayerID.user.rawValue }).map(PlayerState.init(agentPlayer:))
            ?? PlayerState(id: .user)
        let aiPlayer = agentState.players.first(where: { $0.id == PlayerID.ai.rawValue }).map(PlayerState.init(agentPlayer:))
            ?? PlayerState(id: .ai)

        self.init(
            gamePhase: gamePhase,
            turnStep: turnStep,
            players: [userPlayer, aiPlayer],
            tableCards: agentState.tableCards.map(HwatuCard.init(agentCard:)),
            drawPile: agentState.drawPile.map(HwatuCard.init(agentCard:)),
            currentPlayerIndex: agentState.currentPlayerIndex,
            message: agentState.message,
            isReplayMode: agentState.isReplayMode,
            isPaused: agentState.isPaused,
            pendingMatchCard: agentState.pendingMatchCard.map(HwatuCard.init(agentCard:))
        )
    }
}

private extension PlayerState {
    init(agentPlayer: AgentPlayerDTO) {
        let playerID = PlayerID(rawValue: agentPlayer.id) ?? .user
        self.init(
            id: playerID,
            handCards: agentPlayer.handCards.map(HwatuCard.init(agentCard:)),
            capturedCards: agentPlayer.capturedCards.map(HwatuCard.init(agentCard:)),
            score: agentPlayer.score,
            goCount: agentPlayer.goCount,
            ppeokCount: agentPlayer.ppeokCount
        )
    }
}

private extension HwatuCard {
    init(agentCard: AgentCardDTO) {
        let month = CardMonth(rawValue: agentCard.month) ?? .january
        let kind = CardKind(rawValue: agentCard.kind) ?? .junk
        self.init(
            id: agentCard.id,
            month: month,
            slot: agentCard.slot,
            kind: kind
        )
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
