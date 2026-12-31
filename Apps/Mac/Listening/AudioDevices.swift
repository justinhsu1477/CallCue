import CoreAudio

/// The microphone and sound output macOS uses right now, for showing on screen.
///
/// Names never go into the log, because they often contain a person's name.
struct AudioDevices: Equatable {
    var microphone: String?
    var output: String?
    /// The microphone would then hear the other person too.
    var outputIsBuiltInSpeaker = false

    static func current() -> AudioDevices {
        var devices = AudioDevices()
        if let microphone = try? MicrophoneCapture.connectedMicrophone() {
            devices.microphone = try? microphone.readString(kAudioObjectPropertyName)
        }
        if let output = try? ProcessTapCapture.defaultOutput(), output != kAudioObjectUnknown {
            devices.output = try? output.readString(kAudioObjectPropertyName)
            devices.outputIsBuiltInSpeaker = isBuiltInSpeaker(output)
        }
        return devices
    }

    private static func isBuiltInSpeaker(_ device: AudioObjectID) -> Bool {
        let transport = try? device.read(kAudioDevicePropertyTransportType, initial: UInt32(0))
        guard transport == kAudioDeviceTransportTypeBuiltIn else { return false }
        // The headphone jack is built in as well, and reports this source.
        let headphones: UInt32 = 0x6864_706E  // "hdpn"
        let source = try? device.read(
            kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput,
            initial: UInt32(0))
        return source != headphones
    }
}
