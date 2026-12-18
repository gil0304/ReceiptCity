import CoreGraphics
import Foundation
import ImageIO
import UIKit
import Vision

enum OCRServiceError: LocalizedError {
    case missingImage
    case noText

    var errorDescription: String? {
        switch self {
        case .missingImage: "画像を読み込めませんでした。"
        case .noText: "文字を読み取れませんでした。明るい場所で撮り直してください。"
        }
    }
}

enum OCRService {
    private static let languages = [Locale.Language(identifier: "ja-JP"), Locale.Language(identifier: "en-US")]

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

    /// Reads the receipt with the document recognizer and rebuilds printed rows,
    /// so an item name and its price on the far right end up on one line.
    static func recognizeText(in image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else { throw OCRServiceError.missingImage }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)

        var fragments = (try? await documentFragments(cgImage, orientation: orientation)) ?? []
        if fragments.isEmpty {
            fragments = try await plainFragments(cgImage, orientation: orientation)
        }

        let text = ReceiptLayout.rows(from: fragments).joined(separator: "\n")
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw OCRServiceError.noText
        }
        return text
    }

    private static func documentFragments(_ image: CGImage, orientation: CGImagePropertyOrientation) async throws -> [TextFragment] {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = languages
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.minimumTextHeightFraction = 0.008
        request.barcodeDetectionOptions.enabled = false
        let documents = try await request.perform(on: image, orientation: orientation)
        return documents.flatMap { $0.document.text.lines }.compactMap(TextFragment.init)
    }

    private static func plainFragments(_ image: CGImage, orientation: CGImagePropertyOrientation) async throws -> [TextFragment] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        request.minimumTextHeightFraction = 0.008
        return try await request.perform(on: image, orientation: orientation).compactMap(TextFragment.init)
    }
}

/// A piece of recognized text and where it sits on the page (normalized, origin at the bottom left).
struct TextFragment {
    var text: String
    var rect: CGRect
    /// Rise of the text baseline per unit of width; non-zero when the photo is tilted.
    var slope: CGFloat

    init(text: String, rect: CGRect, slope: CGFloat = 0) {
        self.text = text
        self.rect = rect
        self.slope = slope
    }

    init?(_ observation: RecognizedTextObservation) {
        guard let text = observation.topCandidates(1).first?.string,
              !text.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        let box = observation.boundingBox
        let run = observation.topRight.x - observation.topLeft.x
        let slope = run > 0.01 ? (observation.topRight.y - observation.topLeft.y) / run : 0
        self.init(
            text: text,
            rect: CGRect(origin: box.origin, size: CGSize(width: box.width, height: box.height)),
            slope: slope
        )
    }
}

enum ReceiptLayout {
    /// Groups fragments that share a printed row and returns the rows top to bottom,
    /// each read left to right. A slightly tilted photo is straightened first.
    static func rows(from fragments: [TextFragment]) -> [String] {
        struct Row {
            var fragments: [TextFragment]
            var minY: CGFloat
            var maxY: CGFloat
        }

        let slope = pageSlope(fragments)
        // Shear every fragment so rows become horizontal again.
        let straightened = fragments.map { fragment -> TextFragment in
            var copy = fragment
            copy.rect = fragment.rect.offsetBy(dx: 0, dy: -slope * fragment.rect.midX)
            return copy
        }

        var rows: [Row] = []
        for fragment in straightened.sorted(by: { $0.rect.midY > $1.rect.midY }) {
            let rect = fragment.rect
            // Same row when the vertical overlap covers most of the shorter fragment.
            if let index = rows.firstIndex(where: { row in
                let overlap = min(row.maxY, rect.maxY) - max(row.minY, rect.minY)
                return overlap > 0.55 * min(row.maxY - row.minY, rect.height)
            }) {
                rows[index].fragments.append(fragment)
                rows[index].minY = min(rows[index].minY, rect.minY)
                rows[index].maxY = max(rows[index].maxY, rect.maxY)
            } else {
                rows.append(Row(fragments: [fragment], minY: rect.minY, maxY: rect.maxY))
            }
        }

        return rows
            .sorted { ($0.minY + $0.maxY) > ($1.minY + $1.maxY) }
            .map { row in
                row.fragments
                    .sorted { $0.rect.minX < $1.rect.minX }
                    .map { cleaned($0.text) }
                    .joined(separator: " ")
            }
    }

    /// Median baseline slope of the wide lines (headers, addresses, dates).
    /// Short fragments are often reported axis-aligned, so they are only a fallback.
    private static func pageSlope(_ fragments: [TextFragment]) -> CGFloat {
        var slopes = fragments.filter { $0.rect.width >= 0.3 }.map(\.slope)
        if slopes.isEmpty {
            slopes = fragments.filter { $0.rect.width > 0.08 && $0.slope != 0 }.map(\.slope)
        }
        guard !slopes.isEmpty else { return 0 }
        return slopes.sorted()[slopes.count / 2].clamped(-0.2, 0.2)
    }

    /// The recognizer sometimes reads a printed yen sign as a dot or backslash; restore it before prices.
    static func cleaned(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"(^|\s)[·•・\\]\s?(?=[0-9])"#, with: "$1¥", options: .regularExpression)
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
