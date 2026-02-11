import AppKit
import CoreGraphics
import Foundation

public protocol MaskingEngineProtocol: Sendable {
    func applyMask(zones: [MaskZone], to image: CGImage) -> CGImage?
}

public struct MaskingEngine: MaskingEngineProtocol {
    public init() {}

    public func applyMask(zones: [MaskZone], to image: CGImage) -> CGImage? {
        guard !zones.isEmpty else {
            return image
        }

        let width = image.width
        let height = image.height

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(NSColor.black.cgColor)

        for zone in zones {
            let rect = CGRect(
                x: zone.x * Double(width),
                y: zone.y * Double(height),
                width: zone.width * Double(width),
                height: zone.height * Double(height)
            ).integral
            context.fill(rect)
        }

        return context.makeImage()
    }
}
