import CoreEngine
import GoStopUI
import Testing

struct GoStopViewModelSmokeTests {
    @MainActor @Test func startPauseResumeQuitFlow() {
        let vm = GoStopViewModel(engine: GoStopEngine(seed: 101))
        #expect(vm.state.gamePhase == .setup)

        vm.startRound()
        #expect(vm.state.gamePhase == .playing)

        vm.pauseOrResume()
        #expect(vm.state.isPaused)

        vm.pauseOrResume()
        #expect(!vm.state.isPaused)

        vm.quit()
        #expect(vm.state.gamePhase == .setup)
    }

    @MainActor @Test func decisionThenStopEndsRound() {
        let vm = GoStopViewModel(engine: GoStopEngine(seed: 202))
        vm.startRound()

        var safety = 0
        var reachedDecision = false

        while safety < 2_000 {
            safety += 1
            vm.refreshState()
            let state = vm.state

            if state.gamePhase == .gameOver {
                if reachedDecision {
                    break
                }
                vm.startRound()
                continue
            }

            if state.currentPlayerIndex != PlayerID.user.rawValue {
                continue
            }

            switch state.turnStep {
            case .selectHandCard:
                if let card = state.players.first?.handCards.first {
                    vm.playCard(card.id)
                }
            case .matchHandCard, .matchDrawnCard:
                guard let pending = state.pendingMatchCard else { continue }
                guard let match = state.tableCards.first(where: { $0.month == pending.month }) else { continue }
                vm.selectTableCard(match.id)
            case .decision:
                reachedDecision = true
                vm.stop()
                break
            default:
                break
            }
        }

        #expect(reachedDecision)
        #expect(vm.state.gamePhase == .gameOver)
    }
}
