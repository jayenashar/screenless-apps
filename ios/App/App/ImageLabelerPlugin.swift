import Foundation
import Capacitor
import UIKit
import Vision

/// Labels a still photo on the device with Apple's Vision classifier, so a
/// photo taken in Point the Camera never leaves the phone: only the label does.
@objc(ImageLabelerPlugin)
public class ImageLabelerPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "ImageLabelerPlugin"
    public let jsName = "ImageLabeler"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "labelImage", returnType: CAPPluginReturnPromise)
    ]

    /// Vision scores every one of its ~1300 classes. Only the most likely few
    /// are worth sending across the bridge; the game picks its own threshold.
    private let maxLabels = 20

    /// Decode the base64 photo and resolve with { labels: [{ text, confidence }] }.
    @objc func labelImage(_ call: CAPPluginCall) {
        guard let base64 = call.getString("base64"), !base64.isEmpty else {
            call.reject("base64 is required")
            return
        }
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
            call.reject("base64 is not valid")
            return
        }
        guard let image = UIImage(data: data), let cgImage = image.cgImage else {
            call.reject("The photo could not be decoded")
            return
        }

        let orientation = ImageLabelerPlugin.cgOrientation(image.imageOrientation)
        DispatchQueue.global(qos: .userInitiated).async {
            let request = VNClassifyImageRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            do {
                try handler.perform([request])
            } catch {
                call.reject("Labelling failed: \(error.localizedDescription)")
                return
            }
            let observations = (request.results ?? [])
                .sorted { $0.confidence > $1.confidence }
                .prefix(self.maxLabels)
            let labels: [[String: Any]] = observations.map {
                ["text": $0.identifier, "confidence": Double($0.confidence)]
            }
            call.resolve(["labels": labels])
        }
    }

    /// Vision needs the photo's orientation as a CGImagePropertyOrientation.
    private static func cgOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .upMirrored: return .upMirrored
        case .down: return .down
        case .downMirrored: return .downMirrored
        case .left: return .left
        case .leftMirrored: return .leftMirrored
        case .right: return .right
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
