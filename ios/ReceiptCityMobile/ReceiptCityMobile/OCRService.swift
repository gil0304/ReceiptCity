import Foundation
import UIKit
@preconcurrency import Vision
import ImageIO

enum OCRServiceError: LocalizedError {
    case missingImage
    case noText

    var errorDescription: String? {
        switch self {
        case .missingImage: "画像を読み込めませんでした。"
        case .noText: "レシート文字を読み取れませんでした。明るい場所で撮り直してください。"
        }
    }
}

enum OCRService {
    static func recognizeText(in images: [UIImage]) async throws -> String {
        var chunks: [String] = []
        for image in images {
            chunks.append(try await recognizeText(in: image))
        }

        let text = chunks.joined(separator: "\n\n")
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw OCRServiceError.noText
        }
        return text
    }

    static func recognizeText(in image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else { throw OCRServiceError.missingImage }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest { request, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }

                    let observations = request.results as? [VNRecognizedTextObservation] ?? []
                    let lines = observations.compactMap { observation in
                        observation.topCandidates(1).first?.string
                    }

                    let text = lines.joined(separator: "\n")
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        continuation.resume(throwing: OCRServiceError.noText)
                    } else {
                        continuation.resume(returning: text)
                    }
                }

                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["ja-JP", "en-US"]
                request.usesLanguageCorrection = true
                request.minimumTextHeight = 0.012

                let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
