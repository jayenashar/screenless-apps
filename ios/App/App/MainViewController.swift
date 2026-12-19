import UIKit
import Capacitor

/// The app's bridge view controller. App-local plugins are not found by
/// `npx cap sync` (it only scans node_modules), so they are registered here.
class MainViewController: CAPBridgeViewController {
    override open func capacitorDidLoad() {
        bridge?.registerPluginInstance(ImageLabelerPlugin())
        bridge?.registerPluginInstance(SpeechRecognizerPlugin())
        bridge?.registerPluginInstance(SpeechSynthesizerPlugin())
    }
}
