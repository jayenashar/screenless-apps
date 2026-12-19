import Foundation
import Capacitor
import CoreML
import UIKit
import Vision

/// Works out what a still photo is of, on the device, so a photo taken in Point
/// the Camera never leaves the phone: only the label does.
///
/// A classifier run over the whole photo describes the scene ("desk" for a
/// bottle standing on one), so this runs in two steps. Vision's objectness
/// saliency finds the object nearest the middle of the frame, and the crop
/// around it is classified by Apple's MobileNetV2 (ImageNet, int8, bundled as
/// MobileNetV2Int8LUT.mlmodel). With no object found, the middle third of the
/// frame is classified instead. Its JS name and result shape must match
/// `src/utils/nativePlugins.ts` in the web app.
@objc(ImageLabelerPlugin)
public class ImageLabelerPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "ImageLabelerPlugin"
    public let jsName = "ImageLabeler"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "labelImage", returnType: CAPPluginReturnPromise)
    ]

    /// ImageNet has 1000 classes; the game only weighs the first few.
    private let maxLabels = 10

    /// A box smaller than this share of the photo is a speck in the background,
    /// and one larger is the whole scene rather than a thing in it.
    private let minBoxArea: CGFloat = 0.01
    private let maxBoxArea: CGFloat = 0.9

    /// The crop runs this far past the box on every side, as a share of its longer side.
    private let cropPadding: CGFloat = 0.1

    /// Loaded on first use; Xcode compiles the bundled .mlmodel to .mlmodelc.
    private lazy var classifier: Result<VNCoreMLModel, Error> = Result {
        guard let url = Bundle.main.url(forResource: "MobileNetV2Int8LUT", withExtension: "mlmodelc") else {
            throw NSError(domain: "ImageLabeler", code: 1, userInfo: [NSLocalizedDescriptionKey: "The ImageNet model is missing from the app"])
        }
        return try VNCoreMLModel(for: MLModel(contentsOf: url))
    }

    /// Decode the base64 photo and resolve with
    /// { labels: [{ text, confidence }], crop: box, objects: [{ box, labels }] },
    /// every box in fractions of the photo, measured from its top left.
    @objc func labelImage(_ call: CAPPluginCall) {
        guard let base64 = call.getString("base64"), !base64.isEmpty else {
            call.reject("base64 is required")
            return
        }
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
            call.reject("base64 is not valid")
            return
        }
        // The photo is drawn from a canvas, so it is upright with no rotation to apply.
        guard let image = UIImage(data: data), let photo = image.cgImage else {
            call.reject("The photo could not be decoded")
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                call.resolve(try self.label(photo))
            } catch {
                call.reject("Labelling failed: \(error.localizedDescription)")
            }
        }
    }

    private func label(_ photo: CGImage) throws -> [String: Any] {
        let width = CGFloat(photo.width)
        let height = CGFloat(photo.height)

        let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
        try VNImageRequestHandler(cgImage: photo, options: [:]).perform([saliency])
        // Vision measures from the bottom left; the page measures from the top left.
        let observation = saliency.results?.first as? VNSaliencyImageObservation
        let objects: [CGRect] = (observation?.salientObjects ?? []).map {
            let box = $0.boundingBox
            return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }

        let chosen = objects
            .filter { $0.width * $0.height >= minBoxArea && $0.width * $0.height <= maxBoxArea }
            .min { distanceFromMiddle($0) < distanceFromMiddle($1) }
        let target = chosen ?? CGRect(x: 1.0 / 3, y: 1.0 / 3, width: 1.0 / 3, height: 1.0 / 3)
        let crop = squareCrop(target, padding: chosen == nil ? 0 : cropPadding, width: width, height: height)
        guard let cropped = photo.cropping(to: crop) else {
            throw NSError(domain: "ImageLabeler", code: 2, userInfo: [NSLocalizedDescriptionKey: "The crop could not be cut"])
        }

        let request = VNCoreMLRequest(model: try classifier.get())
        request.imageCropAndScaleOption = .scaleFill
        try VNImageRequestHandler(cgImage: cropped, options: [:]).perform([request])
        let labels: [[String: Any]] = ((request.results as? [VNClassificationObservation]) ?? [])
            .sorted { $0.confidence > $1.confidence }
            .prefix(maxLabels)
            .map { ["text": $0.identifier, "confidence": Double($0.confidence)] }

        return [
            "labels": labels,
            "crop": boxObject(CGRect(x: crop.minX / width, y: crop.minY / height, width: crop.width / width, height: crop.height / height)),
            // Saliency finds objects without naming them.
            "objects": objects.map { box -> [String: Any] in ["box": boxObject(box), "labels": [[String: Any]]()] }
        ]
    }

    /// How far a box's centre is from the middle of the photo, squared, in photo fractions.
    private func distanceFromMiddle(_ box: CGRect) -> CGFloat {
        let dx = box.midX - 0.5
        let dy = box.midY - 0.5
        return dx * dx + dy * dy
    }

    /// A square around the box, padded, kept inside the photo, in pixels.
    /// Square because the classifier squashes its input to 224 by 224, which
    /// would stretch a tall bottle into something else.
    private func squareCrop(_ box: CGRect, padding: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        let longer = max(box.width * width, box.height * height)
        let side = max(1, min(longer * (1 + 2 * padding), min(width, height)))
        let left = min(max(0, box.midX * width - side / 2), width - side)
        let top = min(max(0, box.midY * height - side / 2), height - side)
        return CGRect(x: left, y: top, width: side, height: side).integral
    }

    private func boxObject(_ box: CGRect) -> [String: Any] {
        return ["left": Double(box.minX), "top": Double(box.minY), "width": Double(box.width), "height": Double(box.height)]
    }
}
