import CoreEngine
import Foundation
import SwiftUI

#if SWIFT_PACKAGE
#if canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit)
import UIKit
#endif
#endif

@MainActor
public final class GoStopViewModel: ObservableObject {
    @Published public private(set) var state: GameState
    @Published public var transientBanner: String?
    @Published public private(set) var isAIAnimating = false

    private let engine: GoStopEngine
    private var aiTurnTask: Task<Void, Never>?

    public init(engine: GoStopEngine = GoStopEngine(autoResolveAITurns: false)) {
        self.engine = engine
        self.engine.autoResolveAITurns = false
        self.state = engine.snapshot()
    }

    public func startRound() {
        handle(engine.execute(.start), sound: .start)
    }

    public func playCard(_ cardID: UUID) {
        handle(engine.execute(.play(cardID)), sound: .flip)
    }

    public func showHandTapHint() {
        let message: String
        switch state.gamePhase {
        case .setup:
            message = "게임 시작하기를 눌러 라운드를 시작하세요"
        case .gameOver:
            message = "Play Again으로 다음 라운드를 시작하세요"
        case .dealing, .scoring:
            message = "라운드 상태 전환 중입니다. 잠시만 기다려주세요"
        case .playing:
            if state.isPaused {
                message = "일시정지 상태입니다. Resume을 눌러주세요"
            } else if state.currentPlayerIndex != PlayerID.user.rawValue {
                message = "AI 턴입니다. 잠시 기다려주세요"
            } else {
                switch state.turnStep {
                case .matchHandCard, .matchDrawnCard:
                    message = "테이블에서 같은 월(月) 카드를 선택하세요"
                case .decision:
                    message = "Go 또는 Stop을 선택하세요"
                case .drawCard, .turnComplete, .selectHandCard:
                    message = "지금은 손패를 낼 수 없는 단계입니다 (\(state.turnStep.rawValue))"
                }
            }
        }

        FeedbackManager.shared.play(.error)
        transientBanner = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, self.transientBanner == message else { return }
            self.transientBanner = nil
        }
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
        if state.gamePhase == .playing,
           !state.isPaused,
           !state.isReplayMode,
           state.currentPlayerIndex == PlayerID.ai.rawValue {
            aiTurnTask?.cancel()
            aiTurnTask = nil
            _ = engine.runSingleAITurnStep()
            state = engine.snapshot()
        }
        scheduleAIMovesIfNeeded()
    }

    public func applyExternalState(_ next: GameState, animated: Bool = true) {
        guard next != state else { return }
        aiTurnTask?.cancel()
        aiTurnTask = nil
        isAIAnimating = false

        if animated {
            withAnimation(.easeInOut(duration: 0.16)) {
                state = next
            }
        } else {
            state = next
        }
    }

    private func handle(_ result: Result<GameState, EngineError>, sound: FeedbackManager.SoundType) {
        switch result {
        case let .success(next):
            withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                state = next
            }
            FeedbackManager.shared.play(sound)
            maybeShowBanner(for: next)
            scheduleAIMovesIfNeeded()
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

    private func scheduleAIMovesIfNeeded() {
        guard state.gamePhase == .playing,
              !state.isPaused,
              !state.isReplayMode,
              state.currentPlayerIndex == PlayerID.ai.rawValue else {
            aiTurnTask?.cancel()
            aiTurnTask = nil
            isAIAnimating = false
            return
        }

        if aiTurnTask != nil {
            return
        }

        isAIAnimating = true
        aiTurnTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.aiTurnTask = nil
                self.isAIAnimating = false
            }
            var safetyCounter = 0

            while !Task.isCancelled,
                  self.state.gamePhase == .playing,
                  !self.state.isPaused,
                  !self.state.isReplayMode,
                  self.state.currentPlayerIndex == PlayerID.ai.rawValue,
                  safetyCounter < 160 {
                safetyCounter += 1
                try? await Task.sleep(nanoseconds: 280_000_000)

                let moved = self.engine.runSingleAITurnStep()
                let next = self.engine.snapshot()
                withAnimation(.spring(response: 0.33, dampingFraction: 0.87)) {
                    self.state = next
                }
                self.maybeShowBanner(for: next)

                if !moved {
                    break
                }
            }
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
            let userCapturedCount = vm.state.players[safe: PlayerID.user.rawValue]?.capturedCards.count ?? 0
            let opponentCapturedCount = vm.state.players[safe: PlayerID.ai.rawValue]?.capturedCards.count ?? 0
            let layout = LayoutMetrics(
                containerSize: proxy.size,
                tableCardCount: vm.state.tableCards.count,
                userCapturedCount: userCapturedCount,
                opponentCapturedCount: opponentCapturedCount
            )
            ZStack {
                TableBackgroundView()
                    .ignoresSafeArea()

                VStack(spacing: layout.sectionSpacing) {
                    topBar(layout: layout)
                        .frame(height: layout.topBarHeight, alignment: .top)
                    opponentArea(layout: layout, isAnimating: vm.isAIAnimating)
                        .frame(height: layout.opponentSectionHeight)
                    middleBoard(layout: layout)
                        .frame(height: layout.tableSectionHeight)
                    handArea(layout: layout)
                        .frame(height: layout.handSectionHeight)
                }
                .padding(.horizontal, layout.horizontalPadding)
                .padding(.vertical, layout.verticalPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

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

    private func topBar(layout: LayoutMetrics) -> some View {
        let chipScoreFont: CGFloat = layout.compact ? 18 : 22
        let chipTitleFont: CGFloat = layout.compact ? 10 : 11
        let buttonFont: CGFloat = layout.compact ? 12 : 13
        let statusFont: CGFloat = layout.compact ? 11 : 13

        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                scoreChip(
                    title: "YOU",
                    score: vm.state.players[safe: 0]?.score ?? 0,
                    highlight: vm.state.currentPlayerIndex == 0,
                    titleFont: chipTitleFont,
                    scoreFont: chipScoreFont
                )
                Spacer()
                scoreChip(
                    title: "AI",
                    score: vm.state.players[safe: 1]?.score ?? 0,
                    highlight: vm.state.currentPlayerIndex == 1,
                    titleFont: chipTitleFont,
                    scoreFont: chipScoreFont
                )
            }

            HStack(spacing: 10) {
                controlButton(
                    title: vm.state.isPaused ? "Resume" : "Pause",
                    identifier: "gostop.control.pause_resume",
                    fontSize: buttonFont
                ) {
                    vm.pauseOrResume()
                }
                controlButton(title: "Quit", identifier: "gostop.control.quit", fontSize: buttonFont) { vm.quit() }
                Spacer()
                if vm.isAIAnimating {
                    Text("AI PLAYING…")
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.45), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.yellow.opacity(0.35), lineWidth: 1))
                        .transition(.opacity.combined(with: .scale))
                }
                Text(statusText)
                    .font(.system(size: statusFont, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, layout.compact ? 10 : 12)
                    .padding(.vertical, layout.compact ? 5 : 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .accessibilityIdentifier("gostop.status.text")
            }
        }
    }

    private func opponentArea(layout: LayoutMetrics, isAnimating: Bool) -> some View {
        let handCards = vm.state.players[safe: PlayerID.ai.rawValue]?.handCards ?? []
        let capturedCards = vm.state.players[safe: PlayerID.ai.rawValue]?.capturedCards ?? []

        return VStack(alignment: .leading, spacing: layout.compact ? 6 : 8) {
            HStack {
                Text("Opponent Hand")
                    .font(.system(size: layout.compact ? 12 : 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                Text("\(handCards.count) cards · cap \(capturedCards.count)")
                    .font(.system(size: layout.compact ? 11 : 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
            }

            stackedCardRows(
                cards: handCards,
                size: layout.miniCardSize,
                spacing: 6,
                rowSpacing: max(4, layout.handRowSpacing),
                maxRows: layout.opponentHandRowCount,
                allowOverlap: true,
                faceDown: true,
                selectableIDs: [],
                identifierPrefix: "gostop.card.opponent_hand",
                tapAction: nil
            )

            if !capturedCards.isEmpty {
                HStack {
                    Text("Opponent Captured")
                        .font(.system(size: layout.compact ? 11 : 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Text(capturedSummaryText(capturedCards))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
        }
        .padding(layout.compact ? 10 : 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isAnimating ? Color.yellow.opacity(0.55) : .white.opacity(0.16), lineWidth: isAnimating ? 1.8 : 1)
        )
        .animation(.easeInOut(duration: 0.22), value: isAnimating)
    }

    private func middleBoard(layout: LayoutMetrics) -> some View {
        let selectableIDs = selectableTableCardIDs()

        return VStack(spacing: 8) {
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
                    stackedCardRows(
                        cards: vm.state.tableCards,
                        size: layout.mainCardSize,
                        spacing: layout.tableCardSpacing,
                        rowSpacing: layout.tableRowSpacing,
                        maxRows: layout.tableRowCount,
                        allowOverlap: true,
                        faceDown: false,
                        selectableIDs: selectableIDs,
                        identifierPrefix: "gostop.card.table"
                    ) { cardID in
                        if selectableIDs.contains(cardID) {
                            vm.selectTableCard(cardID)
                        }
                    }

                    HStack {
                        deckStack(size: layout.captureCardSize)
                        Spacer()
                        Text("\(vm.state.tableCards.count) cards on table")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
                .padding(12)
            }
            .frame(minHeight: layout.tableMinHeight, maxHeight: .infinity, alignment: .top)
        }
    }

    private func handArea(layout: LayoutMetrics) -> some View {
        let handCards = vm.state.players[safe: PlayerID.user.rawValue]?.handCards ?? []
        let capturedCards = vm.state.players[safe: PlayerID.user.rawValue]?.capturedCards ?? []
        let canSelectHand = vm.state.turnStep == .selectHandCard && vm.state.currentPlayerIndex == PlayerID.user.rawValue

        return VStack(alignment: .leading, spacing: layout.compact ? 6 : 8) {
            HStack {
                Text("Your Hand")
                    .font(.system(size: layout.compact ? 12 : 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text("\(handCards.count) cards · cap \(capturedCards.count)")
                    .font(.system(size: layout.compact ? 11 : 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
            }

            stackedCardRows(
                cards: handCards,
                size: layout.mainCardSize,
                spacing: 8,
                rowSpacing: layout.handRowSpacing,
                maxRows: 2,
                allowOverlap: true,
                faceDown: false,
                selectableIDs: canSelectHand ? Set(handCards.map(\.id)) : [],
                identifierPrefix: "gostop.card.hand"
            ) { cardID in
                if canSelectHand {
                    vm.playCard(cardID)
                } else {
                    vm.showHandTapHint()
                }
            }

            let groupedCards = sortedCapturedCards(capturedCards)
            HStack {
                Text("Your Captured")
                    .font(.system(size: layout.compact ? 11 : 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
                Text(capturedSummaryText(capturedCards))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
            }
            fittedCardRow(
                cards: groupedCards,
                size: layout.captureCardSize,
                spacing: 5,
                allowOverlap: true,
                faceDown: false,
                selectableIDs: [],
                identifierPrefix: "gostop.card.user_captured",
                tapAction: nil
            )
        }
        .padding(layout.compact ? 10 : 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        )
        .accessibilityIdentifier("gostop.hand.area")
    }

    private func stackedCardRows(
        cards: [HwatuCard],
        size: CGSize,
        spacing: CGFloat,
        rowSpacing: CGFloat,
        maxRows: Int,
        allowOverlap: Bool,
        faceDown: Bool,
        selectableIDs: Set<UUID>,
        identifierPrefix: String,
        tapAction: ((UUID) -> Void)?
    ) -> some View {
        let rows = splitCardsForRows(cards, maxRows: maxRows)
        return VStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, rowCards in
                fittedCardRow(
                    cards: rowCards,
                    size: size,
                    spacing: spacing,
                    allowOverlap: allowOverlap,
                    faceDown: faceDown,
                    selectableIDs: selectableIDs,
                    identifierPrefix: "\(identifierPrefix).row\(rowIndex)",
                    tapAction: tapAction
                )
            }
        }
    }

    private func splitCardsForRows(_ cards: [HwatuCard], maxRows: Int) -> [[HwatuCard]] {
        guard !cards.isEmpty else { return [[]] }
        let rowCount = max(1, min(maxRows, cards.count))
        var rows: [[HwatuCard]] = []
        var start = 0

        for row in 0..<rowCount {
            let remaining = cards.count - start
            let rowsLeft = rowCount - row
            let count = Int(ceil(Double(remaining) / Double(rowsLeft)))
            let end = min(cards.count, start + count)
            rows.append(Array(cards[start..<end]))
            start = end
        }
        return rows
    }

    private func fittedCardRow(
        cards: [HwatuCard],
        size: CGSize,
        spacing: CGFloat,
        allowOverlap: Bool = true,
        showsOverflowBadge: Bool = false,
        faceDown: Bool,
        selectableIDs: Set<UUID>,
        identifierPrefix: String,
        tapAction: ((UUID) -> Void)?
    ) -> some View {
        GeometryReader { proxy in
            let availableWidth = max(proxy.size.width, size.width)
            let preferredStep = size.width + spacing
            let maxNoOverlap = max(1, Int(floor((availableWidth + spacing) / preferredStep)))
            let visibleCards: [HwatuCard] = allowOverlap ? cards : Array(cards.prefix(maxNoOverlap))
            let hiddenCount = cards.count - visibleCards.count
            let step = allowOverlap
                ? rowStep(
                    cardCount: cards.count,
                    cardWidth: size.width,
                    availableWidth: availableWidth,
                    preferredGap: spacing
                )
                : preferredStep

            ZStack(alignment: .leading) {
                ForEach(Array(visibleCards.enumerated()), id: \.element.id) { index, card in
                    if let tapAction {
                        Button {
                            tapAction(card.id)
                        } label: {
                            CardView(
                                card: card,
                                isSelectable: selectableIDs.contains(card.id),
                                namespace: cardNamespace,
                                size: size,
                                isFaceDown: faceDown
                            )
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .offset(x: CGFloat(index) * step)
                        .accessibilityIdentifier("\(identifierPrefix).\(card.id.uuidString)")
                    } else {
                        CardView(
                            card: card,
                            isSelectable: selectableIDs.contains(card.id),
                            namespace: cardNamespace,
                            size: size,
                            isFaceDown: faceDown
                        )
                        .offset(x: CGFloat(index) * step)
                        .accessibilityIdentifier("\(identifierPrefix).\(card.id.uuidString)")
                    }
                }

                if showsOverflowBadge, hiddenCount > 0 {
                    HStack {
                        Spacer()
                        Text("+\(hiddenCount)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 1))
                    }
                    .padding(.trailing, 2)
                    .padding(.top, 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: size.height + 10)
        .clipped()
    }

    private func rowStep(cardCount: Int, cardWidth: CGFloat, availableWidth: CGFloat, preferredGap: CGFloat) -> CGFloat {
        guard cardCount > 1 else { return 0 }
        let preferred = cardWidth + preferredGap
        let fitting = (availableWidth - cardWidth) / CGFloat(cardCount - 1)
        return max(0, min(preferred, fitting))
    }

    private func sortedCapturedCards(_ cards: [HwatuCard]) -> [HwatuCard] {
        cards.sorted { lhs, rhs in
            let lGroup = captureGroupPriority(lhs)
            let rGroup = captureGroupPriority(rhs)
            if lGroup != rGroup {
                return lGroup < rGroup
            }
            if lhs.month.rawValue != rhs.month.rawValue {
                return lhs.month.rawValue < rhs.month.rawValue
            }
            return lhs.slot < rhs.slot
        }
    }

    private func capturedSummaryText(_ cards: [HwatuCard]) -> String {
        let bright = cards.filter { $0.kind == .bright }.count
        let animal = cards.filter { $0.kind == .animal }.count
        let ribbon = cards.filter { $0.kind == .ribbon }.count
        let junk = cards.filter { $0.kind == .junk }.count

        let groups: [(String, Int)] = [("광", bright), ("10끗", animal), ("5끗", ribbon), ("피", junk)]
        let summary = groups
            .filter { $0.1 > 0 }
            .map { "\($0.0)\($0.1)" }
            .joined(separator: " · ")
        return summary.isEmpty ? "0" : summary
    }

    private func captureGroupPriority(_ card: HwatuCard) -> Int {
        switch card.kind {
        case .bright:
            return 0
        case .animal:
            return 1
        case .ribbon:
            return 2
        case .junk:
            return 3
        }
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
                    scoreChip(
                        title: "YOU",
                        score: vm.state.players[safe: 0]?.score ?? 0,
                        highlight: false,
                        titleFont: 11,
                        scoreFont: 22
                    )
                    scoreChip(
                        title: "AI",
                        score: vm.state.players[safe: 1]?.score ?? 0,
                        highlight: false,
                        titleFont: 11,
                        scoreFont: 22
                    )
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

    private func deckStack(size: CGSize) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.45))
                .frame(width: size.width, height: size.height)
                .offset(x: 3, y: 3)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.65))
                .frame(width: size.width, height: size.height)
                .overlay(Text("DECK\n\(vm.state.drawPile.count)").multilineTextAlignment(.center).font(.system(size: 11, weight: .bold)))
        }
        .accessibilityIdentifier("gostop.deck.stack")
    }

    private func scoreChip(title: String, score: Int, highlight: Bool, titleFont: CGFloat, scoreFont: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: titleFont, weight: .bold, design: .rounded))
            Text("\(score)")
                .font(.system(size: scoreFont, weight: .heavy, design: .rounded))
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

    private func controlButton(title: String, identifier: String, fontSize: CGFloat, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: fontSize, weight: .bold, design: .rounded))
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
        .allowsHitTesting(false)
    }

    private var statusText: String {
        let actor = vm.state.currentPlayerIndex == PlayerID.user.rawValue ? "YOU" : "AI"
        return "\(vm.state.gamePhase.rawValue) · \(vm.state.turnStep.rawValue) · \(actor)"
    }

    private func selectableTableCardIDs() -> Set<UUID> {
        guard vm.state.currentPlayerIndex == PlayerID.user.rawValue,
              vm.state.turnStep == .matchHandCard || vm.state.turnStep == .matchDrawnCard,
              let month = vm.state.pendingMatchCard?.month else {
            return []
        }
        return Set(vm.state.tableCards.filter { $0.month == month }.map(\.id))
    }
}

private struct LayoutMetrics {
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let sectionSpacing: CGFloat
    let topBarHeight: CGFloat
    let compact: Bool
    let handRowCount: Int
    let opponentHandRowCount: Int
    let handRowSpacing: CGFloat

    let mainCardSize: CGSize
    let miniCardSize: CGSize
    let captureCardSize: CGSize
    let tableCardSpacing: CGFloat
    let tableRowSpacing: CGFloat
    let tableRowCount: Int
    let tableMinHeight: CGFloat
    let opponentSectionHeight: CGFloat
    let tableSectionHeight: CGFloat
    let handSectionHeight: CGFloat

    init(containerSize: CGSize, tableCardCount: Int, userCapturedCount: Int, opponentCapturedCount: Int) {
        let horizontalPadding: CGFloat = containerSize.width < 720 ? 10 : 14
        let verticalPadding: CGFloat = containerSize.height < 620 ? 8 : 10
        let sectionSpacing: CGFloat = containerSize.height < 620 ? 6 : 10

        let usableWidth = max(containerSize.width - horizontalPadding * 2, 280.0)
        let usableHeight = max(containerSize.height - verticalPadding * 2, 360.0)

        let compact = usableHeight < 700 || usableWidth < 980
        let topBarHeight: CGFloat = compact ? 64 : 72
        let handRowCount = 2
        let opponentHandRowCount = 1
        let handRowSpacing: CGFloat = compact ? 2 : 4
        let tableCardSpacing: CGFloat = compact ? 4 : 6
        let tableRowSpacing: CGFloat = compact ? 3 : 5
        let tableRowCount = 1

        _ = userCapturedCount

        let cardAspect: CGFloat = 1.45
        let panelPadding: CGFloat = compact ? 6 : 10
        let panelSpacing: CGFloat = compact ? 3 : 6
        let tableLabelHeight: CGFloat = compact ? 14 : 18
        let handHeaderHeight: CGFloat = compact ? 14 : 18
        let capturedHeaderHeight: CGFloat = compact ? 12 : 16
        let opponentHeaderHeight: CGFloat = compact ? 14 : 18
        let opponentCapturedSummaryHeight: CGFloat = opponentCapturedCount > 0 ? (compact ? 10 : 14) : 0
        let handCardSpacing: CGFloat = compact ? 5 : 7

        func candidate(for cardWidth: CGFloat) -> (
            opponentHeight: CGFloat,
            handHeight: CGFloat,
            tableHeight: CGFloat,
            tableMinInnerHeight: CGFloat
        ) {
            let cardHeight = cardWidth * cardAspect
            let rowHeight = cardHeight + 10

            let opponentRowsHeight = rowHeight * CGFloat(opponentHandRowCount)
            let opponentHeight =
                panelPadding * 2
                + opponentHeaderHeight
                + panelSpacing
                + opponentRowsHeight
                + (opponentCapturedSummaryHeight > 0 ? panelSpacing + opponentCapturedSummaryHeight : 0)

            let handRowCountFloat = CGFloat(handRowCount)
            let handExtraGaps = CGFloat(max(0, handRowCount - 1))
            let handRowsHeight = rowHeight * handRowCountFloat + handRowSpacing * handExtraGaps
            let capturedRowHeight = rowHeight
            let handHeight =
                panelPadding * 2
                + handHeaderHeight
                + panelSpacing
                + handRowsHeight
                + panelSpacing
                + capturedHeaderHeight
                + panelSpacing
                + capturedRowHeight

            let tableRowsHeight =
                rowHeight * CGFloat(tableRowCount)
                + tableRowSpacing * CGFloat(max(0, tableRowCount - 1))
            let tableInnerHeight = 20 + tableRowsHeight + 8 + rowHeight
            let tableHeight = tableLabelHeight + 8 + tableInnerHeight

            return (
                opponentHeight: opponentHeight,
                handHeight: handHeight,
                tableHeight: tableHeight,
                tableMinInnerHeight: tableInnerHeight
            )
        }

        let minCardWidth: CGFloat = compact ? 26 : 30
        let contentWidth = max(180, usableWidth - panelPadding * 2)
        let maxCardWidthByHandWidth = max(minCardWidth, (contentWidth - handCardSpacing * 2) / 3)
        let maxCardWidth = min(compact ? 108 : 124, maxCardWidthByHandWidth)
        let sectionBudget = max(120, usableHeight - topBarHeight - sectionSpacing * 3)

        var low = minCardWidth
        var high = max(minCardWidth, maxCardWidth)
        var bestWidth = minCardWidth
        var best = candidate(for: minCardWidth)

        if (best.opponentHeight + best.tableHeight + best.handHeight) <= sectionBudget {
            for _ in 0..<18 {
                let mid = (low + high) / 2
                let attempt = candidate(for: mid)
                let attemptTotal = attempt.opponentHeight + attempt.tableHeight + attempt.handHeight
                if attemptTotal <= sectionBudget {
                    bestWidth = mid
                    best = attempt
                    low = mid
                } else {
                    high = mid
                }
            }
            best = candidate(for: bestWidth)
        }

        let cardHeight = bestWidth * cardAspect
        let uniformSize = CGSize(width: bestWidth, height: cardHeight)
        let minTableSection: CGFloat = 70
        var opponentSectionHeight = best.opponentHeight
        var handSectionHeight = best.handHeight
        let maxFixedSections = max(0, sectionBudget - minTableSection)
        let currentFixedSections = opponentSectionHeight + handSectionHeight
        if currentFixedSections > maxFixedSections, currentFixedSections > 0 {
            let scale = maxFixedSections / currentFixedSections
            opponentSectionHeight *= scale
            handSectionHeight *= scale
        }

        let tableSectionHeight = max(minTableSection, sectionBudget - opponentSectionHeight - handSectionHeight)
        let tableMinHeight = max(52, min(best.tableMinInnerHeight, tableSectionHeight - tableLabelHeight - 8))

        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.sectionSpacing = sectionSpacing
        self.topBarHeight = topBarHeight
        self.compact = compact
        self.handRowCount = handRowCount
        self.opponentHandRowCount = opponentHandRowCount
        self.handRowSpacing = handRowSpacing

        self.mainCardSize = uniformSize
        self.miniCardSize = uniformSize
        self.captureCardSize = uniformSize
        self.tableCardSpacing = tableCardSpacing
        self.tableRowSpacing = tableRowSpacing
        self.tableRowCount = tableRowCount
        self.tableMinHeight = tableMinHeight
        self.opponentSectionHeight = opponentSectionHeight
        self.tableSectionHeight = tableSectionHeight
        self.handSectionHeight = handSectionHeight
    }
}

private struct CardView: View {
    let card: HwatuCard
    let isSelectable: Bool
    let namespace: Namespace.ID
    var size: CGSize = CGSize(width: 58, height: 84)
    var isFaceDown = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(colors: [Color.white, Color(red: 0.95, green: 0.93, blue: 0.89)], startPoint: .top, endPoint: .bottom)
                )
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.black.opacity(0.18), lineWidth: 0.8)

            cardFaceOrBack
                .padding(4)
        }
        .frame(width: size.width, height: size.height)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSelectable ? Color.yellow.opacity(0.85) : Color.clear, lineWidth: 2)
        )
        .shadow(color: .black.opacity(0.30), radius: 7, x: 0, y: 4)
        .rotation3DEffect(.degrees(isSelectable ? -4 : 1.5), axis: (x: 0.6, y: 0.8, z: 0))
        .scaleEffect(isSelectable ? 1.03 : 1.0)
        .matchedGeometryEffect(id: card.id, in: namespace)
        .animation(.spring(response: 0.23, dampingFraction: 0.84), value: isSelectable)
    }

    @ViewBuilder
    private var cardFaceOrBack: some View {
        if isFaceDown {
            cardBack
        } else {
            cardFace
        }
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

    private var cardBack: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.14, green: 0.18, blue: 0.32), Color(red: 0.09, green: 0.10, blue: 0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8)
            VStack(spacing: 2) {
                Text("HWATU")
                    .font(.system(size: 7, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                Image(systemName: "sparkles")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.yellow.opacity(0.9))
            }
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
#if canImport(AppKit)
        if let assetImage = Bundle.module.image(forResource: NSImage.Name(name)) {
            return Image(nsImage: assetImage)
        }
        for ext in ["png", "jpeg", "jpg"] {
            if let url = Bundle.module.url(forResource: name, withExtension: ext),
               let fileImage = NSImage(contentsOf: url) {
                return Image(nsImage: fileImage)
            }
        }
        return nil
#elseif canImport(UIKit)
        if let assetImage = UIImage(named: name, in: .module, compatibleWith: nil) {
            return Image(uiImage: assetImage)
        }
        for ext in ["png", "jpeg", "jpg"] {
            if let url = Bundle.module.url(forResource: name, withExtension: ext),
               let fileImage = UIImage(contentsOfFile: url.path) {
                return Image(uiImage: fileImage)
            }
        }
        return nil
#else
        return Image(name, bundle: .module)
#endif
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
