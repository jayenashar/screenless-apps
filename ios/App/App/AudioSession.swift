import AVFoundation

/// The one audio session both speech plugins use, so the recogniser opening
/// the mic never silences the voice and the voice never shuts the mic.
/// playAndRecord lets speech play while the mic records; defaultToSpeaker
/// sends it to the loudspeaker rather than the earpiece that category picks
/// by default. Setting the same category again is cheap, so each plugin calls
/// this before it starts rather than tracking who set it first.
enum ScreenlessAudioSession {
    static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord
            || !session.categoryOptions.contains(.defaultToSpeaker) {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        }
        try session.setActive(true)
    }
}
