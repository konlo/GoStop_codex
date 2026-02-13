import CoreEngine
import Testing

struct SpecialRuleTests {
    @Test func goMultiplierTable() {
        #expect(ScoreCalculator.applyGoMultiplier(score: 10, goCount: 2, multipliers: [3: 2, 4: 3, 5: 4]) == 10)
        #expect(ScoreCalculator.applyGoMultiplier(score: 10, goCount: 3, multipliers: [3: 2, 4: 3, 5: 4]) == 20)
        #expect(ScoreCalculator.applyGoMultiplier(score: 10, goCount: 4, multipliers: [3: 2, 4: 3, 5: 4]) == 30)
        #expect(ScoreCalculator.applyGoMultiplier(score: 10, goCount: 5, multipliers: [3: 2, 4: 3, 5: 4]) == 40)
        #expect(ScoreCalculator.applyGoMultiplier(score: 10, goCount: 8, multipliers: [3: 2, 4: 3, 5: 4]) == 40)
    }

    @Test func threePpeokTriggersImmediateLose() {
        let engine = GoStopEngine(seed: 99)
        let deck = CardDeckFactory.createFullDeck(seed: 1)

        let played = card(month: .january, slot: 3, from: deck)
        let drawn = card(month: .january, slot: 4, from: deck)
        let userPi = card(month: .february, slot: 3, from: deck)
        let aiHand = card(month: .march, slot: 4, from: deck)

        var user = PlayerState(id: .user, handCards: [played], capturedCards: [userPi], score: 0, goCount: 0, lastGoScore: 0, ppeokCount: 2)
        let ai = PlayerState(id: .ai, handCards: [aiHand], capturedCards: [], score: 0)
        user.score = ScoreCalculator.calculate(for: user.capturedCards).total

        let state = GameState(
            round: 1,
            turn: 0,
            gamePhase: .playing,
            turnStep: .selectHandCard,
            players: [user, ai],
            tableCards: [],
            drawPile: [drawn],
            currentPlayerIndex: 0,
            message: "test"
        )
        engine.replaceStateForTesting(state)

        _ = engine.execute(.play(played.id))

        let next = engine.snapshot()
        #expect(next.gamePhase == .gameOver)
        #expect(next.gameResult?.winner == .ai)
        #expect(next.gameResult?.reason == "3 ppeok")
    }

    @Test func dadakEventRecorded() {
        let engine = GoStopEngine(seed: 123)
        let deck = CardDeckFactory.createFullDeck(seed: 2)

        let hand = card(month: .april, slot: 1, from: deck)
        let table1 = card(month: .april, slot: 2, from: deck)
        let table2 = card(month: .april, slot: 3, from: deck)
        let table3 = card(month: .april, slot: 4, from: deck)
        let draw = card(month: .may, slot: 4, from: deck)
        let aiPi = card(month: .june, slot: 3, from: deck)

        let user = PlayerState(id: .user, handCards: [hand], capturedCards: [], score: 0)
        let ai = PlayerState(id: .ai, handCards: [], capturedCards: [aiPi], score: 0)

        let state = GameState(
            round: 1,
            turn: 0,
            gamePhase: .playing,
            turnStep: .selectHandCard,
            players: [user, ai],
            tableCards: [table1, table2, table3],
            drawPile: [draw],
            currentPlayerIndex: 0,
            message: "test"
        )
        engine.replaceStateForTesting(state)

        _ = engine.execute(.play(hand.id))

        let next = engine.snapshot()
        #expect(next.recentSpecialEvents.contains("dadak"))
        #expect(next.players[0].capturedCards.count >= 4)
    }

    @Test func decisionStepReachableAtThreshold() {
        let engine = GoStopEngine(seed: 777)
        let deck = CardDeckFactory.createFullDeck(seed: 3)

        let hand = card(month: .january, slot: 1, from: deck)
        let extraHand = card(month: .march, slot: 1, from: deck)
        let table = card(month: .january, slot: 2, from: deck)
        let draw = card(month: .february, slot: 4, from: deck)

        var captured: [HwatuCard] = []
        captured.append(contentsOf: deck.filter { $0.kind == .junk }.prefix(15))
        captured.append(contentsOf: deck.filter { $0.kind == .ribbon }.prefix(5))

        var user = PlayerState(id: .user, handCards: [hand, extraHand], capturedCards: captured)
        user.score = ScoreCalculator.calculate(for: captured).total

        let ai = PlayerState(id: .ai, handCards: [], capturedCards: [], score: 0)

        let state = GameState(
            round: 1,
            turn: 0,
            gamePhase: .playing,
            turnStep: .selectHandCard,
            players: [user, ai],
            tableCards: [table],
            drawPile: [draw],
            currentPlayerIndex: 0,
            message: "test"
        )
        engine.replaceStateForTesting(state)

        _ = engine.execute(.play(hand.id))

        let next = engine.snapshot()
        #expect(next.turnStep == .decision)
        #expect(next.currentPlayerIndex == 0)
        #expect(next.players[0].score >= 7)
    }

    @Test func emptyHandForcesStop() {
        let engine = GoStopEngine(seed: 888)
        let deck = CardDeckFactory.createFullDeck(seed: 4)

        let hand = card(month: .january, slot: 1, from: deck)
        let table = card(month: .february, slot: 1, from: deck)
        let draw = card(month: .march, slot: 1, from: deck)
        let aiHand = card(month: .april, slot: 1, from: deck)

        let user = PlayerState(id: .user, handCards: [hand], capturedCards: [], score: 0)
        let ai = PlayerState(id: .ai, handCards: [aiHand], capturedCards: [], score: 0)

        let state = GameState(
            round: 1,
            turn: 0,
            gamePhase: .playing,
            turnStep: .selectHandCard,
            players: [user, ai],
            tableCards: [table],
            drawPile: [draw],
            currentPlayerIndex: PlayerID.user.rawValue,
            message: "test"
        )
        engine.replaceStateForTesting(state)

        _ = engine.execute(.play(hand.id))

        let next = engine.snapshot()
        #expect(next.gamePhase == .gameOver)
        #expect(next.gameResult?.winner == .user)
        #expect(next.gameResult?.reason == "forced stop (empty hand)")
    }

    private func card(month: CardMonth, slot: Int, from deck: [HwatuCard]) -> HwatuCard {
        guard let found = deck.first(where: { $0.month == month && $0.slot == slot }) else {
            fatalError("Card not found month=\(month.rawValue) slot=\(slot)")
        }
        return found
    }
}
