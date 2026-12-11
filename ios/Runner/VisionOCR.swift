import Vision

/// Shared OCR configuration used by ScannerChannel and OcrChannel.
/// The share extension inlines the same settings — keep them in sync.
enum VisionOCR {
    /// Cooking vocabulary fed to Vision as custom words to bias
    /// handwriting recognition toward recipe-related terms.
    static let cookingWords = [
        // Measurements
        "tbsp", "Tbsp", "tsp", "oz", "lb", "lbs",
        "pkg", "ml", "dl", "g", "kg",
        "cup", "cups", "pint", "quart", "gallon",
        "cal", "kcal",
        // Common ingredients
        "flour", "sugar", "butter", "salt", "pepper",
        "vanilla", "cinnamon", "nutmeg", "ginger",
        "baking", "powder", "soda", "yeast",
        "shortening", "margarine", "lard",
        "eggs", "milk", "cream", "yogurt",
        "oats", "raisins", "chocolate", "cocoa",
        // Cooking verbs / terms
        "cream", "sift", "knead", "fold", "whisk",
        "preheat", "grease", "dough", "batter",
    ]

    /// Runs accurate text recognition on a CGImage with optimised
    /// settings for recipe text and handwriting.
    static func recognizeText(
        in cgImage: CGImage
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }

                let observations =
                    request.results as? [VNRecognizedTextObservation]
                        ?? []
                let lines = observations.compactMap {
                    $0.topCandidates(1).first?.string
                }
                continuation.resume(
                    returning: lines.joined(separator: "\n")
                )
            }

            request.recognitionLevel = .accurate
            request.revision =
                VNRecognizeTextRequestRevision3
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = true
            request.customWords = cookingWords

            let handler = VNImageRequestHandler(
                cgImage: cgImage,
                options: [:]
            )
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
