import CoreEngine
import GoStopUI
import Testing

struct PerformanceSmokeTests {
    @MainActor @Test func hundredActionSmoke() {
        let vm = GoStopViewModel()
        vm.startRound()

        var count = 0
        var safety = 0
        while count < 100 && safety < 2_000 {
            safety += 1
            vm.refreshState()
            let state = vm.state
            if state.gamePhase != .playing {
                vm.startRound()
                continue
            }
            if state.currentPlayerIndex == 0,
               state.turnStep == .selectHandCard,
               let card = state.players.first?.handCards.first {
                vm.playCard(card.id)
                count += 1
            } else if state.turnStep == .decision, state.currentPlayerIndex == 0 {
                vm.stop()
                count += 1
            }
        }

        #expect(count >= 1)
    }
}
