import Foundation

public struct ScoreBreakdown: Codable, Hashable, Sendable {
    public let baseScore: Int
    public let components: [String: Int]
    public let total: Int

    public init(baseScore: Int, components: [String: Int], total: Int) {
        self.baseScore = baseScore
        self.components = components
        self.total = total
    }
}

public enum ScoreCalculator {
    public static func calculate(for capturedCards: [HwatuCard]) -> ScoreBreakdown {
        var components: [String: Int] = [:]
        var total = 0

        let brightCards = capturedCards.filter { $0.kind == .bright }
        let brightCount = brightCards.count
        let hasRainBright = brightCards.contains { $0.isRainBright }

        let brightScore: Int
        switch brightCount {
        case 3:
            brightScore = hasRainBright ? 2 : 3
        case 4:
            brightScore = 4
        case 5...:
            brightScore = 15
        default:
            brightScore = 0
        }
        if brightScore > 0 {
            components["bright"] = brightScore
            total += brightScore
        }

        let animalCount = capturedCards.filter { $0.kind == .animal }.count
        if animalCount >= 5 {
            let animalScore = animalCount - 4
            components["animal"] = animalScore
            total += animalScore
        }

        let ribbonCards = capturedCards.filter { $0.kind == .ribbon }
        let ribbonCount = ribbonCards.count
        if ribbonCount >= 5 {
            let ribbonScore = ribbonCount - 4
            components["ribbon"] = ribbonScore
            total += ribbonScore
        }

        let redSet = ribbonCards.filter { $0.ribbonKind == .red }.count >= 3
        let blueSet = ribbonCards.filter { $0.ribbonKind == .blue }.count >= 3
        let grassSet = ribbonCards.filter { $0.ribbonKind == .grass }.count >= 1

        if redSet {
            components["redSet"] = 3
            total += 3
        }
        if blueSet {
            components["blueSet"] = 3
            total += 3
        }
        if grassSet {
            components["grassSet"] = 3
            total += 3
        }

        let godoriCount = capturedCards.filter { $0.isGodoriAnimal }.count
        if godoriCount >= 3 {
            components["godori"] = 5
            total += 5
        }

        let junkValue = capturedCards
            .filter { $0.kind == .junk }
            .reduce(0) { partial, card in partial + (card.isBonusPi ? 2 : 1) }

        if junkValue >= 10 {
            let junkScore = junkValue - 9
            components["junk"] = junkScore
            total += junkScore
        }

        return ScoreBreakdown(baseScore: total, components: components, total: total)
    }

    public static func applyGoMultiplier(
        score: Int,
        goCount: Int,
        multipliers: [Int: Int]
    ) -> Int {
        guard goCount >= 3 else {
            return score
        }
        if let exact = multipliers[goCount] {
            return score * exact
        }
        let maxKey = multipliers.keys.max() ?? 5
        let fallback = multipliers[maxKey] ?? 4
        return score * fallback
    }
}
