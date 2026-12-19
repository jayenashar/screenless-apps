import AVFoundation
import Capacitor
import Foundation

/// The platform's text-to-speech engine, used by the web app's speak() in the
/// native app on both platforms. speak() resolves once the line has been said,
/// or cut short by stop() or by the next line. Speech plays through
/// ScreenlessAudioSession, the session the recogniser shares, so it comes out
/// of the loudspeaker while the mic is open. Mirrors SpeechSynthesizerPlugin.java
/// in the screenless repo.
@objc(SpeechSynthesizerPlugin)
public class SpeechSynthesizerPlugin: CAPPlugin, CAPBridgedPlugin, AVSpeechSynthesizerDelegate {
    public let identifier = "SpeechSynthesizerPlugin"
    public let jsName = "SpeechSynthesizer"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "speak", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise)
    ]

    private let synthesizer = AVSpeechSynthesizer()

    /// Each line being said, resolved when it finishes or is cut short.
    private var speakingCalls: [ObjectIdentifier: CAPPluginCall] = [:]

    override public func load() {
        synthesizer.delegate = self
        synthesizer.usesApplicationAudioSession = true
    }

    /// Say { text, language, rate, pitch, volume }; rate and pitch are on the Web Speech API's scale, 1 being normal.
    @objc func speak(_ call: CAPPluginCall) {
        guard let text = call.getString("text") else {
            call.reject("text is required")
            return
        }
        let language = call.getString("language") ?? "en-US"
        let rate = Float(call.getDouble("rate") ?? 1)
        let pitch = Float(call.getDouble("pitch") ?? 1)
        let volume = Float(call.getDouble("volume") ?? 1)

        DispatchQueue.main.async {
            do {
                try ScreenlessAudioSession.activate()
            } catch {
                call.reject("The audio session could not be opened")
                return
            }
            // A new line replaces the one being said, as the web app's speak() does.
            self.cutShort()

            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: language)
            // Web Speech's rate 1 is the voice's normal pace, which is iOS's default rate.
            utterance.rate = min(max(AVSpeechUtteranceDefaultSpeechRate * rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
            // iOS takes 0.5 to 2; Web Speech takes 0 to 2, so a growl bottoms out at 0.5.
            utterance.pitchMultiplier = min(max(pitch, 0.5), 2)
            utterance.volume = min(max(volume, 0), 1)
            self.speakingCalls[ObjectIdentifier(utterance)] = call
            self.synthesizer.speak(utterance)
        }
    }

    /// Cut the current line short; its speak() resolves.
    @objc func stop(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            self.cutShort()
            call.resolve()
        }
    }

    private func cutShort() {
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        // didCancel arrives later, or not at all for a line not yet started, so resolve now.
        for call in speakingCalls.values { call.resolve() }
        speakingCalls.removeAll()
    }

    private func finish(_ utterance: AVSpeechUtterance) {
        speakingCalls.removeValue(forKey: ObjectIdentifier(utterance))?.resolve()
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish(utterance)
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish(utterance)
    }
}
