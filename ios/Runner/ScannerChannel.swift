@preconcurrency import Flutter
import VisionKit
import Vision
import os.log

/// Bridges Flutter ↔ iOS document scanner via a MethodChannel.
///
/// Presents `VNDocumentCameraViewController` when Flutter calls `scanDocument`,
/// OCRs each scanned page with Vision API, and returns the combined text.
@MainActor
class ScannerChannel: NSObject, VNDocumentCameraViewControllerDelegate {
    static let channelName = "com.carpecarb/scanner"

    private let channel: FlutterMethodChannel
    private let logger = Logger(subsystem: "com.carpecarb", category: "ScannerChannel")

    /// Stored result callback for the in-flight scan. Only one scan can be
    /// active at a time.
    private var pendingResult: FlutterResult?

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            MainActor.assumeIsolated {
                self?.handle(call, result: result)
            }
        }
        logger.info("ScannerChannel initialized on channel '\(Self.channelName)'")
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let method = call.method
        logger.debug("Method call received: '\(method)'")

        switch method {
        case "scanDocument":
            handleScanDocument(result: result)
        default:
            logger.warning("Unknown method called: '\(method)'")
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Scan Document

    private func handleScanDocument(result: @escaping FlutterResult) {
        guard pendingResult == nil else {
            logger.warning("scanDocument: a scan is already in progress")
            result(FlutterError(code: "ALREADY_SCANNING",
                                message: "A scan is already in progress",
                                details: nil))
            return
        }

        guard let rootVC = UIApplication.shared
                .connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)?
                .rootViewController else {
            logger.error("scanDocument: no root view controller")
            result(FlutterError(code: "NO_VIEW_CONTROLLER",
                                message: "Could not find root view controller",
                                details: nil))
            return
        }

        pendingResult = result

        let scanner = VNDocumentCameraViewController()
        scanner.delegate = self
        rootVC.present(scanner, animated: true)
        logger.info("scanDocument: presented document camera")
    }

    // MARK: - VNDocumentCameraViewControllerDelegate

    nonisolated func documentCameraViewController(
        _ controller: VNDocumentCameraViewController,
        didFinishWith scan: VNDocumentCameraScan
    ) {
        Task { @MainActor in
            controller.dismiss(animated: true)
            guard let result = self.pendingResult else { return }
            self.pendingResult = nil

            let pageCount = scan.pageCount
            self.logger.info("Scan completed with \(pageCount) page(s)")

            if pageCount == 0 {
                result(nil)
                return
            }

            var allText: [String] = []
            for i in 0..<pageCount {
                let image = scan.imageOfPage(at: i)
                guard let cgImage = image.cgImage else { continue }
                do {
                    let text = try await self.performOCR(on: cgImage)
                    if !text.isEmpty {
                        allText.append(text)
                    }
                } catch {
                    self.logger.error("OCR failed on page \(i): \(error.localizedDescription)")
                }
            }

            let combined = allText.joined(separator: "\n\n")
            self.logger.info("OCR complete: \(combined.count) characters from \(pageCount) page(s)")
            result(combined.isEmpty ? nil : combined)
        }
    }

    nonisolated func documentCameraViewControllerDidCancel(
        _ controller: VNDocumentCameraViewController
    ) {
        Task { @MainActor in
            controller.dismiss(animated: true)
            self.logger.info("Scan cancelled by user")
            let result = self.pendingResult
            self.pendingResult = nil
            result?(nil)
        }
    }

    nonisolated func documentCameraViewController(
        _ controller: VNDocumentCameraViewController,
        didFailWithError error: Error
    ) {
        Task { @MainActor in
            controller.dismiss(animated: true)
            self.logger.error("Scan failed: \(error.localizedDescription)")
            let result = self.pendingResult
            self.pendingResult = nil
            result?(FlutterError(code: "SCAN_ERROR",
                                 message: error.localizedDescription,
                                 details: nil))
        }
    }

    // MARK: - Vision OCR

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
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
