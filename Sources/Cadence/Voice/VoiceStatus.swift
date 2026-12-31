import CadenceCore
import Foundation

enum VoicePhase: Equatable {
    case idle
    case listening
    case transcribing
    case refining(AgentBackend)
}

extension Notification.Name {
    static let voicePhaseChanged = Notification.Name("CadenceVoicePhaseChanged")
    static let inputModeChanged = Notification.Name("CadenceInputModeChanged")
    static let toggleInputModeRequested = Notification.Name("CadenceToggleInputModeRequested")
}

/// What the voice path is doing right now, for the menu bar icon. Main thread only.
enum VoiceStatus {
    static var phase = VoicePhase.idle {
        didSet {
            if phase != oldValue { NotificationCenter.default.post(name: .voicePhaseChanged, object: nil) }
        }
    }
}

/// Currently active keyboard mode across focused controllers, for the menu bar status header. Main thread only.
enum InputStatus {
    static var mode = InputMode.english {
        didSet {
            if mode != oldValue { NotificationCenter.default.post(name: .inputModeChanged, object: nil) }
        }
    }
}
