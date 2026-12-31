import CoreAudio
import Foundation

struct AudioError: LocalizedError {
    let step: String
    let status: OSStatus

    var errorDescription: String? { "\(step)失敗（代碼 \(status)）" }
}

/// Throws when a Core Audio call did not succeed.
func check(_ status: OSStatus, _ step: String) throws {
    guard status == noErr else { throw AudioError(step: step, status: status) }
}

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    /// Reads a fixed-size property such as a number or an audio format.
    func read<Value: BitwiseCopyable>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, initial: Value
    ) throws -> Value {
        var address = Self.address(selector, scope: scope)
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        try check(
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value), "讀取音訊屬性")
        return value
    }

    func readString(_ selector: AudioObjectPropertySelector) throws -> String {
        var address = Self.address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value), "讀取音訊屬性")
        // Core Audio hands over ownership of the string.
        return value?.takeRetainedValue() as String? ?? ""
    }

    func readObjects(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> [AudioObjectID] {
        var address = Self.address(selector, scope: scope)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size), "讀取音訊清單")
        var objects = [AudioObjectID](
            repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        try check(
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, &objects), "讀取音訊清單")
        return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain)
    }
}
