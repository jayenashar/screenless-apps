import AVFoundation
import Capacitor
import Foundation
import Speech

/// The platform speech recogniser, one utterance per run, reported as separate
/// events so the web app knows when the mic is really open: `ready` once the
/// audio engine is running, then `partial`, `final`, `error` and exactly one
/// `end`. Every event carries the `runId` its start() was given. Error codes
/// use the Web Speech API's names, plus `busy`. Mirrors SpeechRecognizerPlugin.java
/// in the screenless repo; the JS side is src/utils/nativeSpeechRecognition.ts.
@objc(SpeechRecognizerPlugin)
public class SpeechRecognizerPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "SpeechRecognizerPlugin"
    public let jsName = "SpeechRecognizer"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "checkPermissions", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "requestPermissions", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "start", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "abort", returnType: CAPPluginReturnPromise)
    ]

    /// SFSpeechRecognizer never ends a run on silence, so a pause this long
    /// after the last words is taken as the end of the utterance, as Android does.
    private let endOfSpeechSeconds: TimeInterval = 1.2

    /// With nothing said for this long the run ends with `no-speech`, as
    /// Android's does, rather than running into iOS's one-minute cap.
    private let noSpeechSeconds: TimeInterval = 8

    private let audioEngine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?

    /// The run whose events still reach JS, or nil when none is running.
    private var currentRunId: Int?

    // MARK: Permissions

    /// { microphone } is granted only when both the microphone and speech recognition are.
    @objc override public func checkPermissions(_ call: CAPPluginCall) {
        call.resolve(["microphone": SpeechRecognizerPlugin.permissionState()])
    }

    /// Ask for speech recognition, then the microphone, and report the pair as one state.
    @objc override public func requestPermissions(_ call: CAPPluginCall) {
        SFSpeechRecognizer.requestAuthorization { _ in
            AVAudioSession.sharedInstance().requestRecordPermission { _ in
                DispatchQueue.main.async {
                    call.resolve(["microphone": SpeechRecognizerPlugin.permissionState()])
                }
            }
        }
    }

    private static func permissionState() -> String {
        let speech = SFSpeechRecognizer.authorizationStatus()
        let mic = AVAudioSession.sharedInstance().recordPermission
        if speech == .authorized && mic == .granted { return "granted" }
        if speech == .notDetermined || mic == .undetermined { return "prompt" }
        return "denied"
    }

    // MARK: Runs

    /// Begin a run: { runId, language, partialResults }. Resolves once asked; `ready` says when it listens.
    @objc func start(_ call: CAPPluginCall) {
        guard let runId = call.getInt("runId") else {
            call.reject("runId is required")
            return
        }
        let language = call.getString("language") ?? "en-US"
        let isPartialResults = call.getBool("partialResults") ?? true
        call.resolve()
        DispatchQueue.main.async {
            self.beginRun(runId: runId, language: language, isPartialResults: isPartialResults)
        }
    }

    /// End the run and keep what it heard: the final result arrives, then `end`.
    @objc func stop(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            if self.currentRunId != nil { self.finishAudio() }
        }
        call.resolve()
    }

    /// End the run and throw away what it heard; `end` follows at once.
    @objc func abort(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard let runId = self.currentRunId else { return }
            self.closeRun()
            self.emitError(runId, "aborted")
            self.emitEnd(runId)
        }
        call.resolve()
    }

    private func beginRun(runId: Int, language: String, isPartialResults: Bool) {
        if SpeechRecognizerPlugin.permissionState() != "granted" {
            emitError(runId, "not-allowed")
            emitEnd(runId)
            return
        }
        // A run already going is let go of, as abort() would.
        if let staleRunId = currentRunId {
            closeRun()
            emitError(staleRunId, "aborted")
            emitEnd(staleRunId)
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else {
            emitError(runId, "language-not-supported")
            emitEnd(runId)
            return
        }
        guard recognizer.isAvailable else {
            emitError(runId, "network")
            emitEnd(runId)
            return
        }

        do {
            try ScreenlessAudioSession.activate()
        } catch {
            emitError(runId, "audio-capture")
            emitEnd(runId)
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.recognizer = recognizer
        self.request = request
        currentRunId = runId

        let input = audioEngine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                self?.handle(runId: runId, result: result, error: error, isPartialResults: isPartialResults)
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            closeRun()
            // The engine is still winding down the last run.
            emitError(runId, "busy")
            emitEnd(runId)
            return
        }
        armSilence(seconds: noSpeechSeconds)
        notifyListeners("ready", data: ["runId": runId])
    }

    private func handle(runId: Int, result: SFSpeechRecognitionResult?, error: Error?, isPartialResults: Bool) {
        guard runId == currentRunId else { return }
        if let result = result {
            let transcript = result.bestTranscription.formattedString
            if result.isFinal {
                closeRun()
                if !transcript.isEmpty {
                    // Every reading the recogniser weighed, best first: a child's word is often not the first.
                    let alternatives = result.transcriptions.map { $0.formattedString }.filter { !$0.isEmpty }
                    notifyListeners("final", data: ["runId": runId, "transcript": transcript, "alternatives": alternatives])
                }
                emitEnd(runId)
                return
            }
            if !transcript.isEmpty {
                if isPartialResults {
                    notifyListeners("partial", data: ["runId": runId, "transcript": transcript])
                }
                armSilence(seconds: endOfSpeechSeconds)
            }
            return
        }
        if let error = error as NSError? {
            closeRun()
            // iOS reports "no speech detected" (kAFAssistantErrorDomain 1110) as an error.
            NSLog("Screenless: speech recogniser run %d ended with %@ %d", runId, error.domain, error.code)
            notifyListeners("error", data: ["runId": runId, "error": "no-speech", "code": error.code])
            emitEnd(runId)
        }
    }

    /// End the utterance after this long without new words.
    private func armSilence(seconds: TimeInterval) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.finishAudio()
        }
    }

    /// Stop feeding audio, so the task delivers its final result (or a no-speech error).
    private func finishAudio() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
    }

    /// Tear the run down without waiting for anything more from it.
    private func closeRun() {
        currentRunId = nil
        silenceTimer?.invalidate()
        silenceTimer = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        task?.cancel()
        task = nil
        request = nil
    }

    private func emitError(_ runId: Int, _ error: String) {
        notifyListeners("error", data: ["runId": runId, "error": error])
    }

    private func emitEnd(_ runId: Int) {
        notifyListeners("end", data: ["runId": runId])
    }
}
