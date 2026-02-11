import AppKit
import ApplicationServices
import Foundation

public enum SecureFieldMaskingResult: Sendable {
    case mask(MaskZone)
    case unavailable
    case none
}

public protocol SecureFieldMasking: Sendable {
    func detectSecureFieldMask(displayID: UInt32, imageSize: CGSize) -> SecureFieldMaskingResult
}

public struct AccessibilitySecureFieldMasker: SecureFieldMasking {
    public init() {}

    public func detectSecureFieldMask(displayID: UInt32, imageSize: CGSize) -> SecureFieldMaskingResult {
        guard AXIsProcessTrusted() else {
            return .unavailable
        }

        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusedResult = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard focusedResult == .success, let focusedElement = focusedRef else {
            return .none
        }

        let element = focusedElement as! AXUIElement

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = (roleRef as? String)?.lowercased() ?? ""

        var secureRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, "AXSecure" as CFString, &secureRef)
        let secure = (secureRef as? Bool) ?? false

        let isTextRole = role.contains("textfield") || role.contains("textarea") || role.contains("text")
        guard secure || isTextRole else {
            return .none
        }

        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        let pResult = AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef)
        let sResult = AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef)
        guard pResult == .success, sResult == .success else {
            return .none
        }

        guard
            let axPosition = positionRef,
            let axSize = sizeRef,
            CFGetTypeID(axPosition) == AXValueGetTypeID(),
            CFGetTypeID(axSize) == AXValueGetTypeID()
        else {
            return .none
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(axPosition as! AXValue, .cgPoint, &point)
        AXValueGetValue(axSize as! AXValue, .cgSize, &size)

        guard
            let screen = NSScreen.screens.first(where: { screen in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    return false
                }
                return number.uint32Value == displayID
            }) ?? NSScreen.main
        else {
            return .none
        }

        let frame = screen.frame
        guard frame.width > 0, frame.height > 0 else {
            return .none
        }

        let normalizedX = max(0, min(1, (point.x - frame.minX) / frame.width))
        let normalizedY = max(0, min(1, (point.y - frame.minY) / frame.height))
        let normalizedW = max(0, min(1, size.width / frame.width))
        let normalizedH = max(0, min(1, size.height / frame.height))

        let zone = MaskZone(displayID: displayID, x: normalizedX, y: normalizedY, width: normalizedW, height: normalizedH)
        return .mask(zone)
    }
}
