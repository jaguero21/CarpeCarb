@preconcurrency import Flutter
import Vision
import os.log

/// Bridges Flutter ↔ Apple Vision OCR via a MethodChannel.
///
/// Main-actor isolated: Flutter invokes method-channel handlers on the platform
/// thread, and every handler here already hopped to the main actor to perform
/// the Vision request. Saying so once lets the `FlutterResult` callbacks —
/// which are not Sendable — stay on one actor instead of being sent across
/// boundaries.
@MainActor
class OcrChannel {
    static let channelName = "com.carpecarb/ocr"

    private let channel: FlutterMethodChannel
    private let logger = Logger(subsystem: "com.carpecarb", category: "OcrChannel")

    init(messenger: FlutterBinaryMessenger) {
        // No `taskQueue:` on purpose. Without one, Flutter dispatches handlers
        // on the platform task runner — the main thread — which is what lets
        // `handle` be reached through `MainActor.assumeIsolated` below.
        // Adding a task queue here moves handlers off the main thread and turns
        // that into a guaranteed crash, not a race.
        channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            // Flutter calls this on the platform thread, which is the main
            // thread; asserting that is what lets a nonisolated closure reach
            // main-actor state without sending anything across actors.
            MainActor.assumeIsolated {
                self?.handle(call, result: result)
            }
        }
        logger.info("OcrChannel initialized on channel '\(Self.channelName)'")
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let method = call.method
        logger.debug("Method call received: '\(method)'")

        switch method {
        case "recognizeText":
            handleRecognizeText(arguments: call.arguments, result: result)
        default:
            logger.warning("Unknown method called: '\(method)'")
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Method Handlers

    private func handleRecognizeText(arguments: Any?, result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any],
              let imagePath = args["imagePath"] as? String else {
            logger.error("recognizeText: missing or invalid imagePath argument")
            result(FlutterError(code: "INVALID_ARGUMENT",
                                message: "imagePath is required",
                                details: nil))
            return
        }

        logger.info("recognizeText: loading image from path")

        guard let image = UIImage(contentsOfFile: imagePath),
              let cgImage = image.cgImage else {
            logger.error("recognizeText: failed to load image at path")
            result(FlutterError(code: "IMAGE_LOAD_ERROR",
                                message: "Could not load image from path",
                                details: imagePath))
            return
        }

        Task { @MainActor in
            do {
                let text = try await self.performOCR(on: cgImage)
                self.logger.info("recognizeText: completed, \(text.count) characters")
                result(text)
            } catch {
                self.logger.error("recognizeText: Vision request failed: \(error.localizedDescription)")
                result(FlutterError(code: "OCR_ERROR",
                                    message: error.localizedDescription,
                                    details: nil))
            }
        }
    }

    private func performOCR(on cgImage: CGImage) async throws -> String {
        return try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }

                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let lines = observations.compactMap { observation in
                    observation.topCandidates(1).first?.string
                }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }

            request.recognitionLevel = .accurate

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
