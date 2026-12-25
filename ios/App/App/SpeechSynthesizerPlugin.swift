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
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "hasVoice", returnType: CAPPluginReturnPromise)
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
            utterance.voice = SpeechSynthesizerPlugin.voice(for: language)
            // Web Speech's rate 1 is the voice's normal pace, which is iOS's default rate.
            utterance.rate = min(max(AVSpeechUtteranceDefaultSpeechRate * rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
            // iOS takes 0.5 to 2; Web Speech takes 0 to 2, so a growl bottoms out at 0.5.
            utterance.pitchMultiplier = min(max(pitch, 0.5), 2)
            utterance.volume = min(max(volume, 0), 1)
            self.speakingCalls[ObjectIdentifier(utterance)] = call
            self.synthesizer.speak(utterance)
        }
    }

    /// Answer { language } with { hasVoice }, so the page can warn before a name is
    /// read by a voice that cannot say it. AVSpeechSynthesisVoice(language:) falls
    /// back to another region, so the installed voices are matched instead.
    @objc func hasVoice(_ call: CAPPluginCall) {
        guard let language = call.getString("language"), !language.isEmpty else {
            call.reject("language is required")
            return
        }
        call.resolve(["hasVoice": SpeechSynthesizerPlugin.installedLanguages(serving: language).isEmpty == false])
    }

    /// The system's voice for a tag, found among the installed voices first, so
    /// yue-HK reaches the zh-HK voice and gu reaches gu-IN.
    private static func voice(for language: String) -> AVSpeechSynthesisVoice? {
        let tag = normalise(language)
        let serving = installedLanguages(serving: language)
        let best = serving.first { normalise($0) == tag } ?? serving.first
        return AVSpeechSynthesisVoice(language: best ?? language)
    }

    /// The languages of the installed voices that can say a tag.
    private static func installedLanguages(serving language: String) -> [String] {
        let tag = normalise(language)
        return AVSpeechSynthesisVoice.speechVoices().map(\.language).filter { serves(voiceLanguage: normalise($0), tag: tag) }
    }

    /// Whether a voice's language serves a tag, both normalised. A tag with a region
    /// needs that region, so Mandarin is not Cantonese; a bare tag takes any region;
    /// Apple names Cantonese zh-HK, so yue and yue-HK take that too.
    private static func serves(voiceLanguage voice: String, tag: String) -> Bool {
        let isMatch = tag.contains("-") ? voice == tag : voice.split(separator: "-").first.map(String.init) == tag
        return isMatch || ((tag == "yue" || tag == "yue-hk") && voice == "zh-hk")
    }

    private static func normalise(_ tag: String) -> String {
        tag.replacingOccurrences(of: "_", with: "-").lowercased()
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
