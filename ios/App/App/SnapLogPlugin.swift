import Foundation
import Capacitor
import UIKit

/// Point the Camera's opt-in debug log: each snap's photo and a JSON record of
/// what the models made of it, kept in the app's Application Support directory
/// and never uploaded. Only the newest `maxEntries` are kept. share() zips the
/// log and offers it to the share sheet, which is the only way it leaves the
/// phone. Its JS name must match `src/utils/nativePlugins.ts` in the web app.
@objc(SnapLogPlugin)
public class SnapLogPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "SnapLogPlugin"
    public let jsName = "SnapLog"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "add", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "count", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "share", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clear", returnType: CAPPluginReturnPromise)
    ]

    private let maxEntries = 100

    private func directory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent("snap-log", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Every entry's record, oldest first: the names are the time each was added.
    private func records() throws -> [URL] {
        return try FileManager.default.contentsOfDirectory(at: directory(), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @objc func add(_ call: CAPPluginCall) {
        // A snap carries its photo; a guess or a microphone record has none.
        guard let json = call.getString("json") else {
            call.reject("json is required")
            return
        }
        var jpeg: Data?
        if let jpegBase64 = call.getString("jpegBase64") {
            guard let decoded = Data(base64Encoded: jpegBase64, options: .ignoreUnknownCharacters) else {
                call.reject("jpegBase64 is not base64")
                return
            }
            jpeg = decoded
        }
        do {
            let dir = try directory()
            // Zero-padded so the names sort by time.
            let stem = String(format: "%015.0f", Date().timeIntervalSince1970 * 1000)
            try jpeg?.write(to: dir.appendingPathComponent(stem + ".jpg"))
            try Data(json.utf8).write(to: dir.appendingPathComponent(stem + ".json"))
            let all = try records()
            for record in all.prefix(max(0, all.count - maxEntries)) {
                try FileManager.default.removeItem(at: record)
                try? FileManager.default.removeItem(at: record.deletingPathExtension().appendingPathExtension("jpg"))
            }
            let count = try records().count
            call.resolve(["count": count])
        } catch {
            call.reject("Could not save the log entry: \(error.localizedDescription)")
        }
    }

    @objc func count(_ call: CAPPluginCall) {
        do {
            let count = try records().count
            call.resolve(["count": count])
        } catch {
            call.reject("Could not read the log: \(error.localizedDescription)")
        }
    }

    /// Zip the log (a coordinated read "for uploading" hands back a zip of a
    /// directory) and open the share sheet on it.
    @objc func share(_ call: CAPPluginCall) {
        let dir: URL
        do {
            dir = try directory()
            if try records().isEmpty {
                call.reject("The log is empty")
                return
            }
        } catch {
            call.reject("Could not read the log: \(error.localizedDescription)")
            return
        }

        var zipURL: URL?
        var copyError: Error?
        var coordinatorError: NSError?
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("point-the-camera-log-\(stamp).zip")
        NSFileCoordinator().coordinate(readingItemAt: dir, options: .forUploading, error: &coordinatorError) { zipped in
            do {
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.copyItem(at: zipped, to: target)
                zipURL = target
            } catch {
                copyError = error
            }
        }
        guard let zip = zipURL else {
            let error = coordinatorError ?? copyError
            call.reject("Could not zip the log: \(error?.localizedDescription ?? "unknown error")")
            return
        }

        DispatchQueue.main.async {
            guard let controller = self.bridge?.viewController else {
                call.reject("No screen to share from")
                return
            }
            let sheet = UIActivityViewController(activityItems: [zip], applicationActivities: nil)
            // An iPad shows the sheet as a popover, which needs somewhere to point.
            sheet.popoverPresentationController?.sourceView = controller.view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 0, height: 0)
            controller.present(sheet, animated: true)
            call.resolve()
        }
    }

    @objc func clear(_ call: CAPPluginCall) {
        do {
            let dir = try directory()
            for file in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                try FileManager.default.removeItem(at: file)
            }
            call.resolve()
        } catch {
            call.reject("Could not clear the log: \(error.localizedDescription)")
        }
    }
}
