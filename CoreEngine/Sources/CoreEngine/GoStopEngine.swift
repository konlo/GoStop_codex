import Foundation

public enum EngineCommand: Hashable, Sendable {
    case start
    case play(UUID)
    case select(UUID)
    case go
    case stop
    case pause
    case resume
    case quit
}

private enum PendingSelectionSource {
    case fromHand
    case fromDraw
}

public final class GoStopEngine: @unchecked Sendable {
    public private(set) var state: GameState
    public let ruleSet: RuleSet
    public var autoResolveAITurns: Bool

    private var rng: SeededGenerator
    private var pendingSelectionSource: PendingSelectionSource?
    private var turnNoMatchMonth: CardMonth?
    private var turnNoMatchCardID: UUID?
    private var recentLogs: [String] = []

    public init(
        ruleSet: RuleSet = .hangameStyleV1,
        seed: UInt64 = UInt64(Date().timeIntervalSince1970),
        autoResolveAITurns: Bool = true
    ) {
        self.ruleSet = ruleSet
        self.rng = SeededGenerator(seed: seed)
        self.autoResolveAITurns = autoResolveAITurns
        self.state = GameState()
        log("ENGINE", "Initialized seed=\(seed)")
    }

    public func startNewRound() -> GameState {
        _ = execute(.start)
        return state
    }

    public func snapshot() -> GameState {
        state
    }

    public func replaceStateForTesting(_ newState: GameState) {
        state = newState
    }

    public func forceAITurnsForTesting() {
        runAITurnsIfNeeded()
    }

    @discardableResult
    public func runSingleAITurnStep() -> Bool {
        guard state.gamePhase == .playing,
              !state.isPaused,
              !state.isReplayMode,
              state.currentPlayerIndex == PlayerID.ai.rawValue else {
            return false
        }

        do {
            return try performSingleAITurnStep()
        } catch {
            log("ERROR", "AI step error: \(error.localizedDescription)")
            return false
        }
    }

    public func stateDTO() -> AgentStateDTO {
        AgentStateDTO(from: state)
    }

    public func validateDeckDefinition() -> DeckValidationReport {
        CardDeckFactory.validateFullDeckDefinition()
    }

    public func recentDebugLogs(limit: Int = 200) -> [String] {
        guard limit > 0 else { return [] }
        if recentLogs.count <= limit {
            return recentLogs
        }
        return Array(recentLogs.suffix(limit))
    }

    public func execute(_ command: EngineCommand) -> Result<GameState, EngineError> {
        if let error = validate(command: command) {
            log("REJECT", "\(command) rejected: \(error.message)")
            return .failure(error)
        }

        do {
            switch command {
            case .start:
                try startGame()
            case let .play(cardID):
                try play(cardID: cardID, actor: .user)
            case let .select(tableCardID):
                try select(tableCardID: tableCardID, actor: .user)
            case .go:
                try declareGo(actor: .user)
            case .stop:
                try declareStop(actor: .user)
            case .pause:
                try pauseGame()
            case .resume:
                try resumeGame()
            case .quit:
                try quitToSetup()
            }
            if autoResolveAITurns {
                runAITurnsIfNeeded()
            }
            return .success(state)
        } catch let error as EngineError {
            log("ERROR", "\(command) failed: \(error.message)")
            return .failure(error)
        } catch {
            log("ERROR", "\(command) failed unexpectedly: \(error.localizedDescription)")
            return .failure(EngineError(code: .internalError, message: error.localizedDescription))
        }
    }

    @discardableResult
    public func recoverToPlayableState() -> String {
        if state.isReplayMode {
            _ = execute(.quit)
            return "quit replay"
        }
        if state.isPaused {
            _ = execute(.resume)
            return "resume paused"
        }
        if state.gamePhase == .setup || state.gamePhase == .gameOver {
            _ = execute(.start)
            return "start from \(state.gamePhase.rawValue)"
        }
        return "already playable"
    }

    public func checkInvariants() -> [InvariantViolation] {
        var issues: [InvariantViolation] = []

        let allCards = state.tableCards
            + state.drawPile
            + state.players.flatMap { $0.handCards }
            + state.players.flatMap { $0.capturedCards }

        if allCards.count != 48 {
            issues.append(
                InvariantViolation(rule: "total_cards", detail: "Expected 48 cards in all zones, got \(allCards.count)")
            )
        }

        var monthCounter: [Int: Int] = [:]
        allCards.forEach { monthCounter[$0.month.rawValue, default: 0] += 1 }
        for month in 1...12 where monthCounter[month, default: 0] != 4 {
            issues.append(
                InvariantViolation(rule: "month_count", detail: "Month \(month) count is \(monthCounter[month, default: 0])")
            )
        }

        return issues
    }

    private func validate(command: EngineCommand) -> EngineError? {
        switch command {
        case .start:
            guard state.gamePhase == .setup || state.gamePhase == .gameOver else {
                return EngineError(code: .invalidPhase, message: "start is only valid in setup or gameOver")
            }
        case .play:
            guard state.gamePhase == .playing else {
                return EngineError(code: .invalidPhase, message: "play is only valid in playing phase")
            }
            if state.isReplayMode {
                return EngineError(code: .replayMode, message: "play is not available during replay")
            }
            if state.isPaused {
                return EngineError(code: .paused, message: "Game is paused")
            }
            guard state.currentPlayerIndex == PlayerID.user.rawValue else {
                return EngineError(code: .invalidPlayer, message: "play is only valid on player's turn")
            }
            guard state.turnStep == .selectHandCard else {
                return EngineError(code: .invalidStep, message: "play is only valid during selectHandCard")
            }
        case .select:
            guard state.gamePhase == .playing else {
                return EngineError(code: .invalidPhase, message: "select is only valid in playing phase")
            }
            if state.isReplayMode {
                return EngineError(code: .replayMode, message: "select is not available during replay")
            }
            if state.isPaused {
                return EngineError(code: .paused, message: "Game is paused")
            }
            guard state.currentPlayerIndex == PlayerID.user.rawValue else {
                return EngineError(code: .invalidPlayer, message: "select is only valid on player's turn")
            }
            guard state.turnStep == .matchHandCard || state.turnStep == .matchDrawnCard else {
                return EngineError(code: .invalidStep, message: "select is only valid during match step")
            }
        case .go:
            guard state.gamePhase == .playing else {
                return EngineError(code: .invalidPhase, message: "go is only valid in playing phase")
            }
            if state.isReplayMode {
                return EngineError(code: .replayMode, message: "go is not available during replay")
            }
            if state.isPaused {
                return EngineError(code: .paused, message: "Game is paused")
            }
            guard state.currentPlayerIndex == PlayerID.user.rawValue else {
                return EngineError(code: .invalidPlayer, message: "go is only valid on player's turn")
            }
            guard state.turnStep == .decision else {
                return EngineError(code: .invalidStep, message: "go is only valid during decision")
            }
            if state.players[PlayerID.user.rawValue].handCards.isEmpty {
                return EngineError(code: .invalidStep, message: "go is not allowed when hand is empty; stop is required")
            }
        case .stop:
            guard state.gamePhase == .playing else {
                return EngineError(code: .invalidPhase, message: "stop is only valid in playing phase")
            }
            if state.isReplayMode {
                return EngineError(code: .replayMode, message: "stop is not available during replay")
            }
            if state.isPaused {
                return EngineError(code: .paused, message: "Game is paused")
            }
            guard state.currentPlayerIndex == PlayerID.user.rawValue else {
                return EngineError(code: .invalidPlayer, message: "stop is only valid on player's turn")
            }
            guard state.turnStep == .decision else {
                return EngineError(code: .invalidStep, message: "stop is only valid during decision")
            }
        case .pause:
            if state.isPaused {
                return EngineError(code: .alreadyPaused, message: "Game is already paused")
            }
            guard state.gamePhase == .playing || state.gamePhase == .dealing || state.gamePhase == .scoring else {
                return EngineError(code: .invalidPhase, message: "pause is only valid during active game")
            }
            if state.isReplayMode {
                return EngineError(code: .replayMode, message: "pause is not available during replay")
            }
        case .resume:
            if !state.isPaused {
                return EngineError(code: .notPaused, message: "Game is not paused")
            }
        case .quit:
            if state.gamePhase == .setup && !state.isPaused && !state.isReplayMode {
                return EngineError(code: .alreadySetup, message: "Already in setup")
            }
        }
        return nil
    }

    private func startGame() throws {
        state.round += (state.gamePhase == .setup ? 0 : 1)
        state.turn = 0
        state.gameResult = nil
        state.goDeclarerIndex = nil
        state.isReplayMode = false
        state.isPaused = false
        state.recentSpecialEvents = []
        state.pendingMatchCard = nil
        turnNoMatchMonth = nil
        turnNoMatchCardID = nil
        pendingSelectionSource = nil

        let deck = CardDeckFactory.createFullDeck()
        let validation = CardDeckFactory.validateDeck(deck)
        guard validation.isValid else {
            throw EngineError(code: .internalError, message: validation.errors.joined(separator: " | "))
        }

        var shuffled = deck
        shuffled.shuffle(using: &rng)

        state.players = [PlayerState(id: .user), PlayerState(id: .ai)]
        state.tableCards = []

        state.gamePhase = .dealing
        for playerIndex in 0..<state.players.count {
            for _ in 0..<10 {
                if let card = shuffled.popLast() {
                    state.players[playerIndex].handCards.append(card)
                }
            }
        }
        for _ in 0..<8 {
            if let card = shuffled.popLast() {
                state.tableCards.append(card)
            }
        }

        state.drawPile = shuffled
        state.currentPlayerIndex = Int(rng.next() % 2)
        state.gamePhase = .playing
        state.turnStep = .selectHandCard
        state.message = "Round started"
        updateAllScores()
        log("ENGINE", "start accepted currentPlayer=\(state.currentPlayerIndex)")
    }

    private func play(cardID: UUID, actor: PlayerID) throws {
        guard state.currentPlayerIndex == actor.rawValue else {
            throw EngineError(code: .invalidPlayer, message: "Not \(actor) turn")
        }
        guard let handIndex = state.players[actor.rawValue].handCards.firstIndex(where: { $0.id == cardID }) else {
            throw EngineError(code: .missingCard, message: "Card not found in hand")
        }

        let card = state.players[actor.rawValue].handCards.remove(at: handIndex)
        log("ACTION", "play card=\(card.id) month=\(card.month.rawValue) actor=\(actor.rawValue)")
        try resolvePlayedCard(card, actor: actor)
    }

    private func select(tableCardID: UUID, actor: PlayerID) throws {
        guard state.currentPlayerIndex == actor.rawValue else {
            throw EngineError(code: .invalidPlayer, message: "Not \(actor) turn")
        }
        guard let pending = state.pendingMatchCard else {
            throw EngineError(code: .invalidCardSelection, message: "No pending card to match")
        }
        guard let tableIndex = state.tableCards.firstIndex(where: { $0.id == tableCardID }) else {
            throw EngineError(code: .invalidCardSelection, message: "Selected table card not found")
        }

        let tableCard = state.tableCards[tableIndex]
        guard tableCard.month == pending.month else {
            throw EngineError(code: .invalidCardSelection, message: "Selected card month mismatch")
        }

        state.tableCards.remove(at: tableIndex)
        state.players[actor.rawValue].capturedCards.append(contentsOf: [pending, tableCard])
        state.pendingMatchCard = nil
        state.message = "Selected match"

        let source = pendingSelectionSource
        pendingSelectionSource = nil

        if source == .fromHand {
            try drawCardAndResolve(actor: actor)
        } else {
            endCurrentTurn(actor: actor)
        }
    }

    private func declareGo(actor: PlayerID) throws {
        guard state.currentPlayerIndex == actor.rawValue else {
            throw EngineError(code: .invalidPlayer, message: "Not \(actor) turn")
        }
        guard !state.players[actor.rawValue].handCards.isEmpty else {
            throw EngineError(code: .invalidStep, message: "go is not allowed when hand is empty; stop is required")
        }
        state.players[actor.rawValue].goCount += 1
        state.players[actor.rawValue].lastGoScore = state.players[actor.rawValue].score
        state.goDeclarerIndex = actor.rawValue
        state.message = "Go declared"
        log("ACTION", "go actor=\(actor.rawValue) goCount=\(state.players[actor.rawValue].goCount)")
        advanceTurn()
    }

    private func declareStop(actor: PlayerID) throws {
        guard state.currentPlayerIndex == actor.rawValue else {
            throw EngineError(code: .invalidPlayer, message: "Not \(actor) turn")
        }
        applyStopAndFinish(actor: actor, reason: "stop", logReason: "stop")
    }

    private func applyStopAndFinish(actor: PlayerID, reason: String, logReason: String) {
        let raw = state.players[actor.rawValue].score
        let adjusted = ScoreCalculator.applyGoMultiplier(
            score: raw,
            goCount: state.players[actor.rawValue].goCount,
            multipliers: ruleSet.goMultipliers
        )
        state.players[actor.rawValue].score = adjusted
        finishGame(winner: actor, reason: reason)
        log("ACTION", "stop actor=\(actor.rawValue) reason=\(logReason) raw=\(raw) adjusted=\(adjusted)")
    }

    private func pauseGame() throws {
        state.isPaused = true
        state.message = "Game Paused"
        log("ACTION", "pause")
    }

    private func resumeGame() throws {
        state.isPaused = false
        state.message = "Game Resumed"
        log("ACTION", "resume")
    }

    private func quitToSetup() throws {
        state = GameState()
        pendingSelectionSource = nil
        turnNoMatchMonth = nil
        turnNoMatchCardID = nil
        log("ACTION", "quit to setup")
    }

    private func resolvePlayedCard(_ card: HwatuCard, actor: PlayerID) throws {
        let matches = matchingTableCards(for: card.month)
        switch matches.count {
        case 0:
            state.tableCards.append(card)
            turnNoMatchMonth = card.month
            turnNoMatchCardID = card.id
            state.message = "No match on play"
            try drawCardAndResolve(actor: actor)
        case 1:
            state.tableCards.removeAll { $0.id == matches[0].id }
            state.players[actor.rawValue].capturedCards.append(contentsOf: [card, matches[0]])
            state.message = "Matched played card"
            try drawCardAndResolve(actor: actor)
        case 3:
            state.tableCards.removeAll { $0.month == card.month }
            state.players[actor.rawValue].capturedCards.append(card)
            state.players[actor.rawValue].capturedCards.append(contentsOf: matches)
            registerSpecialEvent("dadak", actor: actor, target: actor.opponent)
            state.message = "Dadak!"
            try drawCardAndResolve(actor: actor)
        default:
            state.pendingMatchCard = card
            state.turnStep = .matchHandCard
            pendingSelectionSource = .fromHand
            state.message = "Select one table card"
        }
    }

    private func drawCardAndResolve(actor: PlayerID) throws {
        state.turnStep = .drawCard
        guard let drawCard = state.drawPile.popLast() else {
            endByDeckDepletion(reason: "draw pile depleted")
            return
        }

        let matches = matchingTableCards(for: drawCard.month)
        switch matches.count {
        case 0:
            state.tableCards.append(drawCard)
            turnNoMatchMonth = nil
            turnNoMatchCardID = nil
            endCurrentTurn(actor: actor)
        case 1:
            let matchedCard = matches[0]
            state.tableCards.removeAll { $0.id == matchedCard.id }
            state.players[actor.rawValue].capturedCards.append(contentsOf: [drawCard, matches[0]])
            if turnNoMatchMonth == drawCard.month {
                if matchedCard.id == turnNoMatchCardID {
                    registerSpecialEvent("ppeok", actor: actor, target: actor.opponent)
                } else {
                    registerSpecialEvent("jjok", actor: actor, target: actor.opponent)
                }
            }
            turnNoMatchMonth = nil
            turnNoMatchCardID = nil
            endCurrentTurn(actor: actor)
        case 3:
            state.tableCards.removeAll { $0.month == drawCard.month }
            state.players[actor.rawValue].capturedCards.append(drawCard)
            state.players[actor.rawValue].capturedCards.append(contentsOf: matches)
            registerSpecialEvent("dadak", actor: actor, target: actor.opponent)
            turnNoMatchMonth = nil
            turnNoMatchCardID = nil
            endCurrentTurn(actor: actor)
        default:
            state.pendingMatchCard = drawCard
            state.turnStep = .matchDrawnCard
            pendingSelectionSource = .fromDraw
            state.message = "Select a drawn-card match"
        }
    }

    private func endCurrentTurn(actor: PlayerID) {
        updateScore(for: actor)

        if state.players[actor.rawValue].ppeokCount >= 3 {
            finishGame(winner: actor.opponent, reason: "3 ppeok")
            return
        }

        if state.players[actor.rawValue].handCards.isEmpty {
            applyStopAndFinish(actor: actor, reason: "forced stop (empty hand)", logReason: "forced-stop-empty-hand")
            return
        }

        if state.players[actor.rawValue].score >= ruleSet.goStopThreshold {
            state.currentPlayerIndex = actor.rawValue
            state.turnStep = .decision
            state.message = "Choose Go or Stop"
            return
        }

        advanceTurn()
    }

    private func advanceTurn() {
        if state.drawPile.isEmpty || state.players.allSatisfy({ $0.handCards.isEmpty }) {
            endByDeckDepletion(reason: "turn advance with no cards")
            return
        }

        state.currentPlayerIndex = (state.currentPlayerIndex + 1) % state.players.count
        state.turn += 1
        state.turnStep = .selectHandCard
        state.message = "Turn \(state.turn)"
    }

    private func endByDeckDepletion(reason: String) {
        updateAllScores()
        let userScore = state.players[PlayerID.user.rawValue].score
        let aiScore = state.players[PlayerID.ai.rawValue].score

        if userScore == aiScore {
            state.gameResult = GameResult(winner: nil, reason: reason, finalScores: [userScore, aiScore])
        } else if userScore > aiScore {
            state.gameResult = GameResult(winner: .user, reason: reason, finalScores: [userScore, aiScore])
        } else {
            state.gameResult = GameResult(winner: .ai, reason: reason, finalScores: [userScore, aiScore])
        }

        state.gamePhase = .gameOver
        state.turnStep = .turnComplete
        state.message = "Game over by deck depletion"
    }

    private func finishGame(winner: PlayerID, reason: String) {
        updateAllScores()
        state.gameResult = GameResult(
            winner: winner,
            reason: reason,
            finalScores: state.players.map { $0.score }
        )
        state.gamePhase = .gameOver
        state.turnStep = .turnComplete
        state.message = "Game over (\(reason))"
    }

    private func registerSpecialEvent(_ event: String, actor: PlayerID, target: PlayerID) {
        guard ruleSet.enableSpecialEvents else { return }
        state.recentSpecialEvents.append(event)
        if state.recentSpecialEvents.count > 32 {
            state.recentSpecialEvents.removeFirst(state.recentSpecialEvents.count - 32)
        }

        switch event {
        case "jjok", "dadak":
            movePi(from: target, to: actor, count: 1)
        case "ppeok":
            state.players[actor.rawValue].ppeokCount += 1
            movePi(from: actor, to: target, count: 1)
        default:
            break
        }
        log("ACTION", "special=\(event) actor=\(actor.rawValue)")
    }

    private func movePi(from: PlayerID, to: PlayerID, count: Int) {
        guard count > 0 else { return }
        for _ in 0..<count {
            guard let idx = state.players[from.rawValue].capturedCards.firstIndex(where: { $0.kind == .junk }) else {
                break
            }
            let card = state.players[from.rawValue].capturedCards.remove(at: idx)
            state.players[to.rawValue].capturedCards.append(card)
        }
    }

    private func matchingTableCards(for month: CardMonth) -> [HwatuCard] {
        state.tableCards.filter { $0.month == month }
    }

    private func updateScore(for player: PlayerID) {
        let score = ScoreCalculator.calculate(for: state.players[player.rawValue].capturedCards)
        state.players[player.rawValue].score = score.total
    }

    private func updateAllScores() {
        for player in PlayerID.allCases {
            updateScore(for: player)
        }
    }

    private func runAITurnsIfNeeded() {
        var safetyCounter = 0
        while state.gamePhase == .playing,
              !state.isPaused,
              !state.isReplayMode,
              state.currentPlayerIndex == PlayerID.ai.rawValue,
              safetyCounter < 200 {
            safetyCounter += 1
            if !runSingleAITurnStep() {
                break
            }
        }
    }

    private func performSingleAITurnStep() throws -> Bool {
        switch state.turnStep {
        case .selectHandCard:
            guard let card = bestAICard() else {
                endByDeckDepletion(reason: "AI has no playable card")
                return false
            }
            try play(cardID: card.id, actor: .ai)
            return true
        case .matchHandCard, .matchDrawnCard:
            guard
                let pending = state.pendingMatchCard,
                let selected = state.tableCards.first(where: { $0.month == pending.month })
            else {
                throw EngineError(code: .invalidCardSelection, message: "AI match selection missing")
            }
            try select(tableCardID: selected.id, actor: .ai)
            return true
        case .decision:
            if state.players[PlayerID.ai.rawValue].handCards.isEmpty {
                try declareStop(actor: .ai)
            } else if state.players[PlayerID.ai.rawValue].goCount >= 2 || state.players[PlayerID.ai.rawValue].score >= 10 {
                try declareStop(actor: .ai)
            } else {
                try declareGo(actor: .ai)
            }
            return true
        case .drawCard, .turnComplete:
            return false
        }
    }

    private func bestAICard() -> HwatuCard? {
        let hand = state.players[PlayerID.ai.rawValue].handCards
        return hand.max { lhs, rhs in
            let lMatches = state.tableCards.filter { $0.month == lhs.month }.count
            let rMatches = state.tableCards.filter { $0.month == rhs.month }.count
            return lMatches < rMatches
        }
    }

    private func log(_ category: String, _ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        recentLogs.append("[\(ts)] [\(category)] \(message) | phase=\(state.gamePhase.rawValue) step=\(state.turnStep.rawValue) player=\(state.currentPlayerIndex)")
        if recentLogs.count > 4000 {
            recentLogs.removeFirst(recentLogs.count - 4000)
        }
    }
}

extension EngineCommand: CustomStringConvertible {
    public var description: String {
        switch self {
        case .start:
            return "start"
        case let .play(cardID):
            return "play(\(cardID))"
        case let .select(tableCardID):
            return "select(\(tableCardID))"
        case .go:
            return "go"
        case .stop:
            return "stop"
        case .pause:
            return "pause"
        case .resume:
            return "resume"
        case .quit:
            return "quit"
        }
    }
}
