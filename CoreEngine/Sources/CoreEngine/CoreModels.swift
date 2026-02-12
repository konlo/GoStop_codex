import CryptoKit
import Foundation

public enum PlayerID: Int, Codable, CaseIterable, Sendable {
    case user = 0
    case ai = 1

    public var opponent: PlayerID {
        self == .user ? .ai : .user
    }
}

public enum GamePhase: String, Codable, Hashable, Sendable {
    case setup
    case dealing
    case playing
    case scoring
    case gameOver
}

public enum TurnStep: String, Codable, Hashable, Sendable {
    case selectHandCard
    case matchHandCard
    case drawCard
    case matchDrawnCard
    case decision
    case turnComplete
}

public enum CardMonth: Int, Codable, CaseIterable, Sendable {
    case january = 1
    case february = 2
    case march = 3
    case april = 4
    case may = 5
    case june = 6
    case july = 7
    case august = 8
    case september = 9
    case october = 10
    case november = 11
    case december = 12
}

public enum CardKind: String, Codable, Sendable {
    case bright
    case animal
    case ribbon
    case junk
}

public enum RibbonKind: String, Codable, Sendable {
    case red
    case blue
    case grass
    case plain
}

public struct HwatuCard: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let month: CardMonth
    public let slot: Int
    public let kind: CardKind
    public let ribbonKind: RibbonKind?
    public let isBonusPi: Bool
    public let isRainBright: Bool
    public let isGodoriAnimal: Bool

    public init(
        id: UUID = UUID(),
        month: CardMonth,
        slot: Int,
        kind: CardKind,
        ribbonKind: RibbonKind? = nil,
        isBonusPi: Bool = false,
        isRainBright: Bool = false,
        isGodoriAnimal: Bool = false
    ) {
        self.id = id
        self.month = month
        self.slot = slot
        self.kind = kind
        self.ribbonKind = ribbonKind
        self.isBonusPi = isBonusPi
        self.isRainBright = isRainBright
        self.isGodoriAnimal = isGodoriAnimal
    }
}

public struct DeckValidationReport: Codable, Hashable, Sendable {
    public let isValid: Bool
    public let totalCards: Int
    public let cardsPerMonth: [Int: Int]
    public let uniqueSlotPerMonth: [Int: Int]
    public let errors: [String]

    public init(
        isValid: Bool,
        totalCards: Int,
        cardsPerMonth: [Int: Int],
        uniqueSlotPerMonth: [Int: Int],
        errors: [String]
    ) {
        self.isValid = isValid
        self.totalCards = totalCards
        self.cardsPerMonth = cardsPerMonth
        self.uniqueSlotPerMonth = uniqueSlotPerMonth
        self.errors = errors
    }
}

public struct RuleSet: Codable, Hashable, Sendable {
    public let goStopThreshold: Int
    public let goMultipliers: [Int: Int]
    public let enableSpecialEvents: Bool
    public let specialPenaltyPolicy: String

    public init(
        goStopThreshold: Int,
        goMultipliers: [Int: Int],
        enableSpecialEvents: Bool,
        specialPenaltyPolicy: String
    ) {
        self.goStopThreshold = goStopThreshold
        self.goMultipliers = goMultipliers
        self.enableSpecialEvents = enableSpecialEvents
        self.specialPenaltyPolicy = specialPenaltyPolicy
    }

    public static let hangameStyleV1 = RuleSet(
        goStopThreshold: 7,
        goMultipliers: [3: 2, 4: 3, 5: 4],
        enableSpecialEvents: true,
        specialPenaltyPolicy: "jjok/dadak:+pi1, ppeok:-pi1, 3ppeok:lose"
    )
}

public struct PlayerState: Codable, Hashable, Sendable {
    public var id: PlayerID
    public var handCards: [HwatuCard]
    public var capturedCards: [HwatuCard]
    public var score: Int
    public var goCount: Int
    public var lastGoScore: Int
    public var ppeokCount: Int

    public init(
        id: PlayerID,
        handCards: [HwatuCard] = [],
        capturedCards: [HwatuCard] = [],
        score: Int = 0,
        goCount: Int = 0,
        lastGoScore: Int = 0,
        ppeokCount: Int = 0
    ) {
        self.id = id
        self.handCards = handCards
        self.capturedCards = capturedCards
        self.score = score
        self.goCount = goCount
        self.lastGoScore = lastGoScore
        self.ppeokCount = ppeokCount
    }
}

public struct GameResult: Codable, Hashable, Sendable {
    public let winner: PlayerID?
    public let reason: String
    public let finalScores: [Int]

    public init(winner: PlayerID?, reason: String, finalScores: [Int]) {
        self.winner = winner
        self.reason = reason
        self.finalScores = finalScores
    }
}

public struct GameState: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var round: Int
    public var turn: Int
    public var gamePhase: GamePhase
    public var turnStep: TurnStep
    public var players: [PlayerState]
    public var tableCards: [HwatuCard]
    public var drawPile: [HwatuCard]
    public var currentPlayerIndex: Int
    public var goDeclarerIndex: Int?
    public var gameResult: GameResult?
    public var message: String
    public var isReplayMode: Bool
    public var isPaused: Bool
    public var pendingMatchCard: HwatuCard?
    public var recentSpecialEvents: [String]

    public init(
        schemaVersion: Int = 2,
        round: Int = 1,
        turn: Int = 0,
        gamePhase: GamePhase = .setup,
        turnStep: TurnStep = .selectHandCard,
        players: [PlayerState] = [PlayerState(id: .user), PlayerState(id: .ai)],
        tableCards: [HwatuCard] = [],
        drawPile: [HwatuCard] = [],
        currentPlayerIndex: Int = 0,
        goDeclarerIndex: Int? = nil,
        gameResult: GameResult? = nil,
        message: String = "Welcome to GoStop",
        isReplayMode: Bool = false,
        isPaused: Bool = false,
        pendingMatchCard: HwatuCard? = nil,
        recentSpecialEvents: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.round = round
        self.turn = turn
        self.gamePhase = gamePhase
        self.turnStep = turnStep
        self.players = players
        self.tableCards = tableCards
        self.drawPile = drawPile
        self.currentPlayerIndex = currentPlayerIndex
        self.goDeclarerIndex = goDeclarerIndex
        self.gameResult = gameResult
        self.message = message
        self.isReplayMode = isReplayMode
        self.isPaused = isPaused
        self.pendingMatchCard = pendingMatchCard
        self.recentSpecialEvents = recentSpecialEvents
    }

    public var currentPlayer: PlayerState {
        players[currentPlayerIndex]
    }

    public func stateHash() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else {
            return ""
        }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public struct AgentCardDTO: Codable, Hashable, Sendable {
    public let id: UUID
    public let month: Int
    public let slot: Int
    public let kind: String

    public init(from card: HwatuCard) {
        self.id = card.id
        self.month = card.month.rawValue
        self.slot = card.slot
        self.kind = card.kind.rawValue
    }
}

public struct AgentPlayerDTO: Codable, Hashable, Sendable {
    public let id: Int
    public let handCards: [AgentCardDTO]
    public let capturedCards: [AgentCardDTO]
    public let score: Int
    public let goCount: Int
    public let ppeokCount: Int

    public init(from player: PlayerState) {
        self.id = player.id.rawValue
        self.handCards = player.handCards.map(AgentCardDTO.init)
        self.capturedCards = player.capturedCards.map(AgentCardDTO.init)
        self.score = player.score
        self.goCount = player.goCount
        self.ppeokCount = player.ppeokCount
    }
}

public struct AgentStateDTO: Codable, Hashable, Sendable {
    public let gamePhase: String
    public let turnStep: String
    public let players: [AgentPlayerDTO]
    public let tableCards: [AgentCardDTO]
    public let drawPile: [AgentCardDTO]
    public let currentPlayerIndex: Int
    public let isReplayMode: Bool
    public let isPaused: Bool
    public let message: String
    public let pendingMatchCard: AgentCardDTO?

    public init(from state: GameState) {
        self.gamePhase = state.gamePhase.rawValue
        self.turnStep = state.turnStep.rawValue
        self.players = state.players.map(AgentPlayerDTO.init)
        self.tableCards = state.tableCards.map(AgentCardDTO.init)
        self.drawPile = state.drawPile.map(AgentCardDTO.init)
        self.currentPlayerIndex = state.currentPlayerIndex
        self.isReplayMode = state.isReplayMode
        self.isPaused = state.isPaused
        self.message = state.message
        self.pendingMatchCard = state.pendingMatchCard.map(AgentCardDTO.init)
    }
}

public enum APIErrorCode: String, Codable, Hashable, Sendable {
    case invalidPhase
    case invalidStep
    case invalidPlayer
    case paused
    case replayMode
    case missingCard
    case invalidCardSelection
    case alreadyPaused
    case notPaused
    case alreadySetup
    case unknownAction
    case internalError
}

public struct APICommandV2: Codable, Hashable, Sendable {
    public let action: String
    public let requestId: String?
    public let cardId: UUID?
    public let tableCardId: UUID?
    public let options: [String: String]?

    public init(
        action: String,
        requestId: String? = nil,
        cardId: UUID? = nil,
        tableCardId: UUID? = nil,
        options: [String: String]? = nil
    ) {
        self.action = action
        self.requestId = requestId
        self.cardId = cardId
        self.tableCardId = tableCardId
        self.options = options
    }
}

public struct APIResponseV2: Codable, Hashable, Sendable {
    public let status: String
    public let message: String?
    public let error: String?
    public let errorCode: APIErrorCode?
    public let state: AgentStateDTO?
    public let traceId: String
    public let timingMs: Int
    public let deckValidation: DeckValidationReport?
    public let recentLogs: [String]?
    public let artifactRootPath: String?

    public init(
        status: String,
        message: String? = nil,
        error: String? = nil,
        errorCode: APIErrorCode? = nil,
        state: AgentStateDTO? = nil,
        traceId: String,
        timingMs: Int,
        deckValidation: DeckValidationReport? = nil,
        recentLogs: [String]? = nil,
        artifactRootPath: String? = nil
    ) {
        self.status = status
        self.message = message
        self.error = error
        self.errorCode = errorCode
        self.state = state
        self.traceId = traceId
        self.timingMs = timingMs
        self.deckValidation = deckValidation
        self.recentLogs = recentLogs
        self.artifactRootPath = artifactRootPath
    }
}

public struct EngineError: Error, Codable, Hashable, Sendable {
    public let code: APIErrorCode
    public let message: String

    public init(code: APIErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

public struct InvariantViolation: Codable, Hashable, Sendable {
    public let rule: String
    public let detail: String

    public init(rule: String, detail: String) {
        self.rule = rule
        self.detail = detail
    }
}
