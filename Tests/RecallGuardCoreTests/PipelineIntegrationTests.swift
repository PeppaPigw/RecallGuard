import AppKit
import CoreGraphics
import XCTest
@testable import RecallGuardCore

final class PipelineIntegrationTests: XCTestCase {
    func testPipelineRedactsBeforePersistence() async throws {
        let store = InMemorySliceStore()
        let stateMachine = CaptureStateMachine(initialState: .off)
        _ = await stateMachine.apply(.enable)

        let context = CaptureContext(
            source: SliceSource(displayID: 1),
            frontApp: FrontAppMetadata(bundleID: "com.apple.TextEdit", name: "TextEdit", pid: 1),
            window: WindowMetadata(title: "Draft")
        )

        let captureEngine = PluggableCaptureEngine(
            mode: .startStopPerCapture,
            captureService: MockCaptureService(context: context)
        )

        let pipeline = CapturePipeline(
            stateMachine: stateMachine,
            captureEngine: captureEngine,
            firewall: PrivacyFirewall(preset: .open),
            maskingEngine: PassthroughMaskingEngine(),
            ocr: MockOCR(text: "OTP 123456 and email test@example.com"),
            redactor: RedactionEngine(),
            keywordExtractor: KeywordExtractor(),
            dedup: DedupEngine(),
            store: store
        )

        let result = await pipeline.runOnce(interval: 300)

        guard case let .stored(slice) = result else {
            XCTFail("Expected stored slice")
            return
        }

        XCTAssertFalse(slice.textRedacted.contains("123456"))
        XCTAssertFalse(slice.textRedacted.contains("test@example.com"))
        XCTAssertTrue(slice.textRedacted.contains("[REDACTED:OTP]"))
        XCTAssertTrue(slice.textRedacted.contains("[REDACTED:EMAIL]"))

        let stored = try store.latestSlice()
        XCTAssertNotNil(stored)
        XCTAssertEqual(stored?.textRedacted, slice.textRedacted)
    }

    func testPipelineSkipsWhenBlockedByFirewall() async throws {
        let store = InMemorySliceStore()
        let stateMachine = CaptureStateMachine(initialState: .off)
        _ = await stateMachine.apply(.enable)

        let context = CaptureContext(
            source: SliceSource(displayID: 1),
            frontApp: FrontAppMetadata(bundleID: "com.1password.1password", name: "1Password", pid: 1),
            window: WindowMetadata(title: "Vault")
        )

        let captureEngine = PluggableCaptureEngine(
            mode: .startStopPerCapture,
            captureService: MockCaptureService(context: context)
        )

        let pipeline = CapturePipeline(
            stateMachine: stateMachine,
            captureEngine: captureEngine,
            firewall: PrivacyFirewall(preset: .strict),
            maskingEngine: PassthroughMaskingEngine(),
            ocr: MockOCR(text: "sensitive"),
            redactor: RedactionEngine(),
            keywordExtractor: KeywordExtractor(),
            dedup: DedupEngine(),
            store: store
        )

        let result = await pipeline.runOnce(interval: 300)

        guard case .skipped = result else {
            XCTFail("Expected skipped result")
            return
        }
        XCTAssertNil(try store.latestSlice())
    }
}

private final class InMemorySliceStore: SlicePersisting, @unchecked Sendable {
    private var slices: [TimeSlice] = []
    private let lock = NSLock()

    func upsertTimeSlice(_ slice: TimeSlice) throws {
        lock.lock()
        defer { lock.unlock() }
        if let index = slices.firstIndex(where: { $0.id == slice.id }) {
            slices[index] = slice
        } else {
            slices.append(slice)
        }
    }

    func latestSlice() throws -> TimeSlice? {
        lock.lock()
        defer { lock.unlock() }
        return slices.sorted { $0.tsEnd > $1.tsEnd }.first
    }

    func extendSlice(id: UUID, newEnd: Date) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let index = slices.firstIndex(where: { $0.id == id }) else { return }
        slices[index].tsEnd = newEnd
    }
}

private struct MockCaptureService: FrameCaptureService {
    let context: CaptureContext

    func captureOnce() async throws -> CapturedFrame {
        CapturedFrame(cgImage: Self.blankImage(), timestamp: Date(), context: context)
    }

    private static func blankImage() -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil,
            width: 64,
            height: 64,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return context.makeImage()!
    }
}

private struct MockOCR: OCRRecognizing {
    let text: String

    func recognize(image: CGImage, languageHints: [String]) async throws -> OCRResult {
        OCRResult(
            blocks: [TextBlock(kind: .line, text: text, confidence: 0.99)],
            joinedText: text,
            confidenceAverage: 0.99
        )
    }
}

private struct PassthroughMaskingEngine: MaskingEngineProtocol {
    func applyMask(zones: [MaskZone], to image: CGImage) -> CGImage? {
        image
    }
}
