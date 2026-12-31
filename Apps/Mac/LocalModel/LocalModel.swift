import Foundation
import FoundationModels

/// Apple's on-device model, for everything that reads a call. Requests made at the same time wait
/// for each other inside the system, so none has to be held back here.
enum LocalModel {
    static func ready() throws(LocalModelError) -> SystemLanguageModel {
        let model = SystemLanguageModel.default
        if case .unavailable(let reason) = model.availability { throw LocalModelError(reason) }
        guard model.supportsLocale(Locale(identifier: "zh_TW")) else {
            throw .languageNotSupported
        }
        return model
    }
}

/// Why the model cannot be used at all, in words for the user.
enum LocalModelError: LocalizedError {
    case deviceNotEligible
    case appleIntelligenceOff
    case modelNotReady
    case languageNotSupported
    case unavailable

    fileprivate init(_ reason: SystemLanguageModel.Availability.UnavailableReason) {
        self =
            switch reason {
            case .deviceNotEligible: .deviceNotEligible
            case .appleIntelligenceNotEnabled: .appleIntelligenceOff
            case .modelNotReady: .modelNotReady
            @unknown default: .unavailable
            }
    }

    var errorDescription: String? {
        switch self {
        case .deviceNotEligible: "這台 Mac 不支援 Apple Intelligence，所以不能用這個功能。"
        case .appleIntelligenceOff:
            "請先到「系統設定 → Apple Intelligence 與 Siri」打開 Apple Intelligence，再試一次。"
        case .modelNotReady: "Apple 的本地模型還在準備中，可能正在下載。請過一會兒再試。"
        case .languageNotSupported: "這台 Mac 的本地模型還不支援台灣國語。"
        case .unavailable: "Apple 的本地模型現在不能用。請過一會兒再試。"
        }
    }
}
