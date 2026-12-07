import UIKit
import Social
import Vision

/// Share extension entry point.  Accepts plain-text or image items; for
/// images it runs on-device OCR (Vision) so the extracted recipe text lands
/// in the same App Group UserDefaults slot that text shares use.  The app
/// reads and clears `sharedRecipeText` on every resume.
class ShareViewController: SLComposeServiceViewController {

    private let appGroupID = "group.com.carpecarb.shared"
    private let sharedRecipeTextKey = "sharedRecipeText"

    // MARK: - SLComposeServiceViewController

    override func isContentValid() -> Bool { true }

    override func didSelectPost() {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem,
              let attachments = item.attachments else {
            extensionContext?.completeRequest(returningItems: nil)
            return
        }

        // Prefer plain text; fall back to an image if none found.
        if let textProvider = attachments.first(where: {
            $0.hasItemConformingToTypeIdentifier("public.plain-text")
        }) {
            textProvider.loadItem(forTypeIdentifier: "public.plain-text") { [weak self] data, _ in
                let text: String
                if let str = data as? String {
                    text = str
                } else if let url = data as? URL,
                          let str = try? String(contentsOf: url, encoding: .utf8) {
                    text = str
                } else {
                    text = ""
                }
                self?.writeAndComplete(text)
            }
        } else if let imageProvider = attachments.first(where: {
            $0.hasItemConformingToTypeIdentifier("public.image")
        }) {
            imageProvider.loadItem(forTypeIdentifier: "public.image") { [weak self] data, _ in
                let image: UIImage?
                if let img = data as? UIImage {
                    image = img
                } else if let url = data as? URL,
                          let img = UIImage(contentsOfFile: url.path) {
                    image = img
                } else if let imgData = data as? Data {
                    image = UIImage(data: imgData)
                } else {
                    image = nil
                }
                guard let cgImage = image?.cgImage else {
                    self?.writeAndComplete("")
                    return
                }
                self?.recognizeText(in: cgImage)
            }
        } else {
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    override func configurationItems() -> [Any]! { [] }

    // MARK: - Helpers

    private func recognizeText(in cgImage: CGImage) {
        let request = VNRecognizeTextRequest { [weak self] request, error in
            if error != nil {
                // OCR failed; complete the extension with empty text rather than hanging.
                self?.writeAndComplete("")
                return
            }
            let observations = request.results as? [VNRecognizedTextObservation] ?? []
            let lines = observations.compactMap { $0.topCandidates(1).first?.string }
            self?.writeAndComplete(lines.joined(separator: "\n"))
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            // handler.perform threw synchronously (e.g. invalid image); complete with empty text.
            writeAndComplete("")
        }
    }

    private func writeAndComplete(_ text: String) {
        if !text.isEmpty,
           let defaults = UserDefaults(suiteName: appGroupID) {
            defaults.set(text, forKey: sharedRecipeTextKey)
            defaults.synchronize()
        }
        extensionContext?.completeRequest(returningItems: nil)
    }
}
