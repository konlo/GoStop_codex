import Foundation

#if canImport(AVFoundation)
import AVFoundation
#endif

#if canImport(AudioToolbox)
import AudioToolbox
#endif

#if canImport(UIKit)
import UIKit
#endif

@MainActor
public final class FeedbackManager {
    public enum SoundType {
        case start
        case flip
        case match
        case go
        case stop
        case pause
        case resume
        case error
    }

    public static let shared = FeedbackManager()

#if canImport(AVFoundation)
    private let synth = AVSpeechSynthesizer()
#endif

    private init() {}

    public func play(_ type: SoundType) {
#if canImport(AudioToolbox)
        let systemID: SystemSoundID
        switch type {
        case .flip:
            systemID = 1104
        case .match:
            systemID = 1110
        case .go:
            systemID = 1025
        case .stop:
            systemID = 1016
        case .pause:
            systemID = 1103
        case .resume:
            systemID = 1104
        case .start:
            systemID = 1000
        case .error:
            systemID = 1053
        }
        AudioServicesPlaySystemSound(systemID)
#endif

#if canImport(UIKit)
        let feedback = UINotificationFeedbackGenerator()
        switch type {
        case .error:
            feedback.notificationOccurred(.error)
        case .stop:
            feedback.notificationOccurred(.success)
        default:
            let impact = UIImpactFeedbackGenerator(style: .soft)
            impact.impactOccurred()
        }
#endif
    }

    public func playSpecial(event: String) {
#if canImport(AVFoundation)
        let utterance = AVSpeechUtterance(string: event)
        utterance.voice = AVSpeechSynthesisVoice(language: "ko-KR")
        utterance.rate = 0.5
        synth.speak(utterance)
#endif
        play(.match)
    }
}
