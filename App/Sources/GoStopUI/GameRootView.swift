import CoreEngine
import Foundation
import SwiftUI

@MainActor
public final class GoStopViewModel: ObservableObject {
    @Published public private(set) var state: GameState
    @Published public var transientBanner: String?

    private let engine: GoStopEngine

    public init(engine: GoStopEngine = GoStopEngine()) {
        self.engine = engine
        self.state = engine.snapshot()
    }

    public func startRound() {
        let initial = engine.execute(.start)
        switch initial {
        case .failure:
            handle(initial, sound: .start)
        case .success:
            var settled = engine.snapshot()

            // If the round ended immediately, retry once so users don't get stuck on instant game-over.
            if settled.gamePhase == .gameOver {
                _ = engine.execute(.start)
                settled = engine.snapshot()
            }

            // If AI started, settle AI actions so the board reaches an interactive user state.
            var guardCounter = 0
            while settled.gamePhase == .playing,
                  settled.currentPlayerIndex != PlayerID.user.rawValue,
                  guardCounter < 24 {
                guardCounter += 1
                engine.forceAITurnsForTesting()
                settled = engine.snapshot()
            }

            handle(.success(settled), sound: .start)
        }
    }

    public func playCard(_ cardID: UUID) {
        handle(engine.execute(.play(cardID)), sound: .flip)
    }

    public func selectTableCard(_ cardID: UUID) {
        handle(engine.execute(.select(cardID)), sound: .match)
    }

    public func go() {
        handle(engine.execute(.go), sound: .go)
    }

    public func stop() {
        handle(engine.execute(.stop), sound: .stop)
    }

    public func pauseOrResume() {
        if state.isPaused {
            handle(engine.execute(.resume), sound: .resume)
        } else {
            handle(engine.execute(.pause), sound: .pause)
        }
    }

    public func quit() {
        handle(engine.execute(.quit), sound: .stop)
    }

    public func refreshState() {
        state = engine.snapshot()
    }

    private func handle(_ result: Result<GameState, EngineError>, sound: FeedbackManager.SoundType) {
        switch result {
        case let .success(next):
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                state = next
            }
            FeedbackManager.shared.play(sound)
            maybeShowBanner(for: next)
        case let .failure(error):
            FeedbackManager.shared.play(.error)
            transientBanner = error.message
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, self.transientBanner == error.message else { return }
                self.transientBanner = nil
            }
        }
    }

    private func maybeShowBanner(for state: GameState) {
        if let event = state.recentSpecialEvents.last {
            transientBanner = event.uppercased()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard let self, self.transientBanner == event.uppercased() else { return }
                self.transientBanner = nil
            }
            FeedbackManager.shared.playSpecial(event: event)
        }
    }
}

public struct GameRootView: View {
    @StateObject private var vm: GoStopViewModel
    @Namespace private var cardNamespace

    public init(viewModel: GoStopViewModel = GoStopViewModel()) {
        _vm = StateObject(wrappedValue: viewModel)
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                TableBackgroundView()
                    .ignoresSafeArea()

                VStack(spacing: 12) {
                    topBar
                    middleBoard(height: proxy.size.height * 0.48)
                    handArea
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if vm.state.turnStep == .decision && vm.state.currentPlayerIndex == PlayerID.user.rawValue {
                    goStopOverlay
                }

                if vm.state.gamePhase == .setup {
                    setupOverlay
                }

                if vm.state.gamePhase == .gameOver {
                    gameOverOverlay
                }

                if let banner = vm.transientBanner {
                    bannerView(text: banner)
                }
            }
            .accessibilityIdentifier("gostop.root")
        }
    }

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                scoreChip(title: "YOU", score: vm.state.players[safe: 0]?.score ?? 0, highlight: vm.state.currentPlayerIndex == 0)
                Spacer()
                scoreChip(title: "AI", score: vm.state.players[safe: 1]?.score ?? 0, highlight: vm.state.currentPlayerIndex == 1)
            }

            HStack(spacing: 10) {
                controlButton(title: vm.state.isPaused ? "Resume" : "Pause", identifier: "gostop.control.pause_resume") {
                    vm.pauseOrResume()
                }
                controlButton(title: "Quit", identifier: "gostop.control.quit") { vm.quit() }
                Spacer()
                Text(statusText)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .accessibilityIdentifier("gostop.status.text")
            }
        }
    }

    private func middleBoard(height: CGFloat) -> some View {
        VStack(spacing: 8) {
            Text("Table")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))

            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.07, green: 0.31, blue: 0.20),
                                Color(red: 0.05, green: 0.22, blue: 0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(.white.opacity(0.15), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 16, x: 0, y: 10)

                VStack(spacing: 10) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                        ForEach(vm.state.tableCards, id: \.id) { card in
                            CardView(card: card, isSelectable: isSelectableTableCard(card), namespace: cardNamespace)
                                .accessibilityIdentifier("gostop.card.table.\(card.id.uuidString)")
                                .onTapGesture {
                                    if isSelectableTableCard(card) {
                                        vm.selectTableCard(card.id)
                                    }
                                }
                        }
                    }

                    HStack {
                        deckStack
                        Spacer()
                        capturedStrip(for: vm.state.players[safe: 0]?.capturedCards ?? [])
                    }
                }
                .padding(12)
            }
            .frame(height: height)
        }
    }

    private var handArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your Hand")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(vm.state.players[safe: 0]?.handCards ?? [], id: \.id) { card in
                        CardView(
                            card: card,
                            isSelectable: vm.state.turnStep == .selectHandCard && vm.state.currentPlayerIndex == 0,
                            namespace: cardNamespace
                        )
                        .accessibilityIdentifier("gostop.card.hand.\(card.id.uuidString)")
                        .onTapGesture {
                            guard vm.state.turnStep == .selectHandCard, vm.state.currentPlayerIndex == 0 else { return }
                            vm.playCard(card.id)
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        )
        .accessibilityIdentifier("gostop.hand.area")
    }

    private var setupOverlay: some View {
        overlayCard {
            VStack(spacing: 14) {
                Text("GoStop")
                    .font(.system(size: 40, weight: .heavy, design: .serif))
                    .foregroundStyle(.white)
                Text("한 판 시작")
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                Button("게임 시작하기") { vm.startRound() }
                    .buttonStyle(PrimaryActionButtonStyle())
                    .accessibilityIdentifier("gostop.setup.start")
            }
        }
    }

    private var gameOverOverlay: some View {
        overlayCard {
            VStack(spacing: 14) {
                Text("Round Finished")
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                Text(vm.state.gameResult?.reason ?? "")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                HStack {
                    scoreChip(title: "YOU", score: vm.state.players[safe: 0]?.score ?? 0, highlight: false)
                    scoreChip(title: "AI", score: vm.state.players[safe: 1]?.score ?? 0, highlight: false)
                }
                Button("Play Again") { vm.startRound() }
                    .buttonStyle(PrimaryActionButtonStyle())
                    .accessibilityIdentifier("gostop.gameover.play_again")
            }
        }
    }

    private var goStopOverlay: some View {
        overlayCard {
            VStack(spacing: 10) {
                Text("Go or Stop")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                Text("현재 점수 \(vm.state.players[safe: 0]?.score ?? 0)점")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button("Go") { vm.go() }
                        .buttonStyle(PrimaryActionButtonStyle(base: .orange))
                        .accessibilityIdentifier("gostop.decision.go")
                    Button("Stop") { vm.stop() }
                        .buttonStyle(PrimaryActionButtonStyle(base: .red))
                        .accessibilityIdentifier("gostop.decision.stop")
                }
            }
        }
    }

    private var deckStack: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.45))
                .frame(width: 56, height: 82)
                .offset(x: 3, y: 3)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.65))
                .frame(width: 56, height: 82)
                .overlay(Text("DECK\n\(vm.state.drawPile.count)").multilineTextAlignment(.center).font(.system(size: 11, weight: .bold)))
        }
        .accessibilityIdentifier("gostop.deck.stack")
    }

    private func capturedStrip(for cards: [HwatuCard]) -> some View {
        HStack(spacing: -24) {
            ForEach(cards.prefix(6), id: \.id) { card in
                CardView(card: card, isSelectable: false, namespace: cardNamespace)
                    .frame(width: 54, height: 78)
            }
        }
    }

    private func scoreChip(title: String, score: Int, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .rounded))
            Text("\(score)")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            LinearGradient(
                colors: highlight
                    ? [Color(red: 0.88, green: 0.42, blue: 0.16), Color(red: 0.61, green: 0.19, blue: 0.10)]
                    : [Color.white.opacity(0.22), Color.white.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.22), lineWidth: 1))
    }

    private func controlButton(title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .foregroundStyle(.white)
            .accessibilityIdentifier(identifier)
    }

    private func overlayCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack { content() }
                .padding(24)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.2), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 24, x: 0, y: 14)
                .padding(.horizontal, 34)
        }
    }

    private func bannerView(text: String) -> some View {
        VStack {
            Text(text)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.78), in: Capsule())
                .foregroundStyle(.yellow)
                .overlay(Capsule().strokeBorder(Color.yellow.opacity(0.45), lineWidth: 1))
            Spacer()
        }
        .padding(.top, 24)
        .transition(.asymmetric(insertion: .scale.combined(with: .opacity), removal: .opacity))
    }

    private var statusText: String {
        "\(vm.state.gamePhase.rawValue) · \(vm.state.turnStep.rawValue)"
    }

    private func isSelectableTableCard(_ card: HwatuCard) -> Bool {
        guard vm.state.currentPlayerIndex == 0 else { return false }
        guard vm.state.turnStep == .matchHandCard || vm.state.turnStep == .matchDrawnCard else { return false }
        guard let pending = vm.state.pendingMatchCard else { return false }
        return pending.month == card.month
    }
}

private struct CardView: View {
    let card: HwatuCard
    let isSelectable: Bool
    let namespace: Namespace.ID

    @State private var pressed = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(colors: [Color.white, Color(red: 0.95, green: 0.93, blue: 0.89)], startPoint: .top, endPoint: .bottom)
                )
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.black.opacity(0.18), lineWidth: 0.8)

            cardFace
                .padding(4)
        }
        .frame(width: 58, height: 84)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSelectable ? Color.yellow.opacity(0.85) : Color.clear, lineWidth: 2)
        )
        .shadow(color: .black.opacity(pressed ? 0.1 : 0.28), radius: pressed ? 2 : 7, x: 0, y: pressed ? 1 : 4)
        .rotation3DEffect(.degrees(pressed ? 0 : (isSelectable ? -4 : 1.5)), axis: (x: 0.6, y: 0.8, z: 0))
        .scaleEffect(pressed ? 0.97 : (isSelectable ? 1.03 : 1.0))
        .matchedGeometryEffect(id: card.id, in: namespace)
        .animation(.spring(response: 0.22, dampingFraction: 0.85), value: pressed)
        .onLongPressGesture(minimumDuration: 0.01, maximumDistance: 12, perform: {}, onPressingChanged: { pressing in
            pressed = pressing
        })
    }

    @ViewBuilder
    private var cardFace: some View {
        let assetName = "Month\(card.month.rawValue)_\(card.slot)"
        if let image = ImageLoader.image(named: assetName) {
            image
                .resizable()
                .scaledToFill()
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.2), lineWidth: 0.5))
        } else {
            fallbackArt
        }
    }

    private var fallbackArt: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(red: 0.95, green: 0.90, blue: 0.82))
            VStack(spacing: 2) {
                Text("\(card.month.rawValue)월")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                Text(card.kind.rawValue.uppercased())
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
            }
        }
    }
}

private struct TableBackgroundView: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.17, blue: 0.13),
                    Color(red: 0.04, green: 0.10, blue: 0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [Color(red: 0.12, green: 0.38, blue: 0.29).opacity(0.48), .clear],
                center: .center,
                startRadius: 20,
                endRadius: 540
            )

            Rectangle()
                .fill(Color.black.opacity(0.18))
                .blendMode(.multiply)
                .overlay(
                    LinearGradient(colors: [.clear, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom)
                )
        }
    }
}

private struct PrimaryActionButtonStyle: ButtonStyle {
    var base: Color = Color(red: 0.88, green: 0.43, blue: 0.17)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(
                LinearGradient(colors: [base.opacity(0.95), base.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .shadow(color: .black.opacity(0.25), radius: configuration.isPressed ? 2 : 6, x: 0, y: configuration.isPressed ? 1 : 3)
    }
}

private enum ImageLoader {
    static func image(named name: String) -> Image? {
#if SWIFT_PACKAGE
        if Bundle.module.path(forResource: name, ofType: "jpeg") != nil ||
            Bundle.module.path(forResource: name, ofType: "png") != nil {
            return Image(name, bundle: .module)
        }
        return nil
#else
        return Image(name)
#endif
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
