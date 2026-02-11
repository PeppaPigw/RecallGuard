import AppKit
import CoreGraphics
import CoreText
import XCTest
@testable import RecallGuardCore

final class OCRIntegrationTests: XCTestCase {
    func testVisionOCRRecognizesSyntheticText() async throws {
        let image = makeImage(text: "RecallGuard OCR Test")
        let worker = OCRWorker(maxConcurrent: 1)

        let result = try await worker.recognize(image: image, languageHints: ["en-US"])

        XCTAssertFalse(result.blocks.isEmpty)
        let normalized = result.joinedText.lowercased()
        XCTAssertTrue(normalized.contains("recall") || normalized.contains("ocr"))
    }

    private func makeImage(text: String) -> CGImage {
        let size = CGSize(width: 1200, height: 260)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(NSColor.black.cgColor)

        let ctFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 80, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): ctFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): NSColor.black.cgColor,
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attributed)
        context.textPosition = CGPoint(x: 40, y: 110)
        CTLineDraw(line, context)

        return context.makeImage()!
    }
}
