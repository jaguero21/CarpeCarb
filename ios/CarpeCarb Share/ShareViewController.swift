import UIKit
import Vision

/// No-UI share extension.  Grabs the shared text (or runs OCR on an image),
/// saves it to the App Group UserDefaults, then completes.  The main app
/// picks up the text on its next resume and shows the Recipe Analysis screen
/// pre-filled.
class ShareViewController: UIViewController {

    private let appGroupID = "group.com.carpecarb.shared"
    private let sharedRecipeTextKey = "sharedRecipeText"

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        handleIncomingItems()
    }

    private func handleIncomingItems() {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem,
              let attachments = item.attachments else {
            done()
            return
        }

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
            done()
        }
    }

    /// OCR settings match VisionOCR.swift in the Runner target.
    private func recognizeText(in cgImage: CGImage) {
        let request = VNRecognizeTextRequest { [weak self] request, error in
            if error != nil {
                self?.writeAndComplete("")
                return
            }
            let observations =
                request.results as? [VNRecognizedTextObservation] ?? []
            let lines = observations.compactMap {
                $0.topCandidates(1).first?.string
            }
            self?.writeAndComplete(lines.joined(separator: "\n"))
        }
        request.recognitionLevel = .accurate
        request.revision = VNRecognizeTextRequestRevision3
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        request.customWords = [
            "tbsp", "Tbsp", "tsp", "oz", "lb", "lbs",
            "pkg", "ml", "dl", "g", "kg",
            "cup", "cups", "pint", "quart", "gallon",
            "cal", "kcal",
            "flour", "sugar", "butter", "salt", "pepper",
            "vanilla", "cinnamon", "nutmeg", "ginger",
            "baking", "powder", "soda", "yeast",
            "shortening", "margarine", "lard",
            "eggs", "milk", "cream", "yogurt",
            "oats", "raisins", "chocolate", "cocoa",
            "cream", "sift", "knead", "fold", "whisk",
            "preheat", "grease", "dough", "batter",
        ]

        let handler = VNImageRequestHandler(
            cgImage: cgImage,
            options: [:]
        )
        do {
            try handler.perform([request])
        } catch {
            writeAndComplete("")
        }
    }

    private func writeAndComplete(_ text: String) {
        if !text.isEmpty,
           let defaults = UserDefaults(suiteName: appGroupID) {
            defaults.set(text, forKey: sharedRecipeTextKey)
            defaults.synchronize()
        }
        DispatchQueue.main.async { [weak self] in
            self?.done()
        }
    }

    private func done() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
