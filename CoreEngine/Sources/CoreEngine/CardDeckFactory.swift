import Foundation

public enum CardDeckFactory {
    public static func createFullDeck(seed: UInt64? = nil) -> [HwatuCard] {
        var deck: [HwatuCard] = []
        for month in CardMonth.allCases {
            deck.append(contentsOf: cardsForMonth(month))
        }
        if let seed {
            var rng = SeededGenerator(seed: seed)
            deck.shuffle(using: &rng)
            return deck
        }
        return deck
    }

    public static func validateFullDeckDefinition() -> DeckValidationReport {
        validateDeck(createFullDeck())
    }

    public static func validateDeck(_ deck: [HwatuCard]) -> DeckValidationReport {
        var errors: [String] = []
        var cardsPerMonth: [Int: Int] = [:]
        var uniqueSlots: [Int: Set<Int>] = [:]

        for card in deck {
            let month = card.month.rawValue
            cardsPerMonth[month, default: 0] += 1
            uniqueSlots[month, default: []].insert(card.slot)
        }

        if deck.count != 48 {
            errors.append("Deck must contain 48 cards, found \(deck.count)")
        }

        for month in 1...12 {
            let count = cardsPerMonth[month, default: 0]
            if count != 4 {
                errors.append("Month \(month) must contain 4 cards, found \(count)")
            }
            let uniqueCount = uniqueSlots[month, default: []].count
            if uniqueCount != 4 {
                errors.append("Month \(month) must contain 4 unique slots, found \(uniqueCount)")
            }
        }

        return DeckValidationReport(
            isValid: errors.isEmpty,
            totalCards: deck.count,
            cardsPerMonth: cardsPerMonth,
            uniqueSlotPerMonth: uniqueSlots.mapValues { $0.count },
            errors: errors
        )
    }

    private static func cardsForMonth(_ month: CardMonth) -> [HwatuCard] {
        switch month {
        case .january:
            return [
                HwatuCard(month: month, slot: 1, kind: .bright),
                HwatuCard(month: month, slot: 2, kind: .ribbon, ribbonKind: .red),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .february:
            return [
                HwatuCard(month: month, slot: 1, kind: .animal, isGodoriAnimal: true),
                HwatuCard(month: month, slot: 2, kind: .ribbon, ribbonKind: .red),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .march:
            return [
                HwatuCard(month: month, slot: 1, kind: .bright),
                HwatuCard(month: month, slot: 2, kind: .ribbon, ribbonKind: .red),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .april:
            return [
                HwatuCard(month: month, slot: 1, kind: .animal, isGodoriAnimal: true),
                HwatuCard(month: month, slot: 2, kind: .ribbon, ribbonKind: .plain),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .may:
            return [
                HwatuCard(month: month, slot: 1, kind: .animal),
                HwatuCard(month: month, slot: 2, kind: .ribbon, ribbonKind: .plain),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .june:
            return [
                HwatuCard(month: month, slot: 1, kind: .animal),
                HwatuCard(month: month, slot: 2, kind: .ribbon, ribbonKind: .blue),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .july:
            return [
                HwatuCard(month: month, slot: 1, kind: .animal),
                HwatuCard(month: month, slot: 2, kind: .ribbon, ribbonKind: .plain),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .august:
            return [
                HwatuCard(month: month, slot: 1, kind: .bright),
                HwatuCard(month: month, slot: 2, kind: .animal, isGodoriAnimal: true),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .september:
            return [
                HwatuCard(month: month, slot: 1, kind: .animal),
                HwatuCard(month: month, slot: 2, kind: .ribbon, ribbonKind: .blue),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .october:
            return [
                HwatuCard(month: month, slot: 1, kind: .animal),
                HwatuCard(month: month, slot: 2, kind: .ribbon, ribbonKind: .blue),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        case .november:
            return [
                HwatuCard(month: month, slot: 1, kind: .bright),
                HwatuCard(month: month, slot: 2, kind: .animal),
                HwatuCard(month: month, slot: 3, kind: .ribbon, ribbonKind: .grass),
                HwatuCard(month: month, slot: 4, kind: .junk, isBonusPi: true)
            ]
        case .december:
            return [
                HwatuCard(month: month, slot: 1, kind: .bright, isRainBright: true),
                HwatuCard(month: month, slot: 2, kind: .junk, isBonusPi: true),
                HwatuCard(month: month, slot: 3, kind: .junk),
                HwatuCard(month: month, slot: 4, kind: .junk)
            ]
        }
    }
}

public struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed == 0 ? 0xA409_3822_299F_31D0 : seed
    }

    public mutating func next() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 2685821657736338717
    }
}
