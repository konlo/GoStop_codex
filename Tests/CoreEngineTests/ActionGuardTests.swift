import CoreEngine
import Foundation
import Testing

struct ActionGuardTests {
    @Test func playRejectedInSetupPhase() {
        let engine = GoStopEngine(seed: 11)
        let fake = UUID()
        let result = engine.execute(.play(fake))

        switch result {
        case .success:
            Issue.record("play should be rejected in setup")
        case let .failure(error):
            #expect(error.code == .invalidPhase)
        }
    }

    @Test func startRejectedWhenAlreadyPlaying() {
        let engine = GoStopEngine(seed: 12)
        _ = engine.execute(.start)

        let result = engine.execute(.start)
        switch result {
        case .success:
            Issue.record("start should be rejected while game is active")
        case let .failure(error):
            #expect(error.code == .invalidPhase)
        }
    }

    @Test func pauseThenPlayRejected() {
        let engine = GoStopEngine(seed: 13)
        _ = engine.execute(.start)
        engine.forceAITurnsForTesting()
        _ = engine.execute(.pause)

        guard let handID = engine.snapshot().players[0].handCards.first?.id else {
            Issue.record("expected at least one card in user hand")
            return
        }

        let result = engine.execute(.play(handID))
        switch result {
        case .success:
            Issue.record("play should be rejected while paused")
        case let .failure(error):
            #expect(error.code == .paused)
        }
    }

    @Test func goRejectedWhenNotDecisionStep() {
        let engine = GoStopEngine(seed: 14)
        _ = engine.execute(.start)
        engine.forceAITurnsForTesting()

        let result = engine.execute(.go)
        switch result {
        case .success:
            Issue.record("go should be rejected unless decision step")
        case let .failure(error):
            #expect(error.code == .invalidStep)
        }
    }

    @Test func recoverToPlayableStateFromSetup() {
        let engine = GoStopEngine(seed: 15)
        let text = engine.recoverToPlayableState()
        #expect(text.contains("start from") || text == "already playable")
        #expect(engine.snapshot().gamePhase == .playing)
    }

    @Test func goRejectedWhenHandEmptyAtDecision() {
        let engine = GoStopEngine(seed: 16)
        let state = GameState(
            round: 1,
            turn: 0,
            gamePhase: .playing,
            turnStep: .decision,
            players: [
                PlayerState(id: .user, handCards: [], capturedCards: [], score: 8),
                PlayerState(id: .ai, handCards: [], capturedCards: [], score: 0)
            ],
            tableCards: [],
            drawPile: [],
            currentPlayerIndex: PlayerID.user.rawValue,
            message: "decision"
        )
        engine.replaceStateForTesting(state)

        let result = engine.execute(.go)
        switch result {
        case .success:
            Issue.record("go should be rejected when user hand is empty")
        case let .failure(error):
            #expect(error.code == .invalidStep)
            #expect(error.message.contains("hand is empty"))
        }
    }
}
