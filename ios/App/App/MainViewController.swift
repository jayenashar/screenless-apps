import UIKit
import WebKit
import Capacitor

/// The app's bridge view controller. App-local plugins are not found by
/// `npx cap sync` (it only scans node_modules), so they are registered here.
class MainViewController: CAPBridgeViewController {
    /// Set by ImmersivePlugin while a game runs.
    var isHomeIndicatorHidden = false {
        didSet { setNeedsUpdateOfHomeIndicatorAutoHidden() }
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        return isHomeIndicatorHidden
    }

    override open func capacitorDidLoad() {
        bridge?.registerPluginInstance(ImageLabelerPlugin())
        bridge?.registerPluginInstance(ImmersivePlugin())
        bridge?.registerPluginInstance(SnapLogPlugin())
        bridge?.registerPluginInstance(SpeechRecognizerPlugin())
        bridge?.registerPluginInstance(SpeechSynthesizerPlugin())
        // A running game owns a history entry, so the edge swipe back is what
        // ends it and returns to its Settings, as Android's back does.
        webView?.allowsBackForwardNavigationGestures = true
    }
}
