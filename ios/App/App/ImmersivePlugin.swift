import Foundation
import Capacitor
import UIKit

/// Gives a running game the whole screen. iOS has no element fullscreen, so
/// the page asks for this natively: the status bar hides and the screen stays awake for as long as the game runs.
@objc(ImmersivePlugin)
public class ImmersivePlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "ImmersivePlugin"
    public let jsName = "Immersive"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "enter", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "exit", returnType: CAPPluginReturnPromise)
    ]

    @objc func enter(_ call: CAPPluginCall) {
        setImmersive(true)
        call.resolve()
    }

    @objc func exit(_ call: CAPPluginCall) {
        setImmersive(false)
        call.resolve()
    }

    private func setImmersive(_ isImmersive: Bool) {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = isImmersive
            guard let controller = self.bridge?.viewController as? MainViewController else { return }
            // The home indicator belongs to Capacitor's own SystemBars plugin,
            // which overrides prefersHomeIndicatorAutoHidden in its module.
            controller.setStatusBarVisible(!isImmersive)
        }
    }
}
