import Foundation

public struct NoImageAuditResult: Sendable {
    public var violations: [URL]

    public var isClean: Bool {
        violations.isEmpty
    }
}

public struct NoImageAudit {
    private let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "bmp", "gif", "webp"]

    public init() {}

    public func scan(directories: [URL]) -> NoImageAuditResult {
        var violations: [URL] = []

        for directory in directories {
            guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else {
                continue
            }

            for case let fileURL as URL in enumerator {
                guard imageExtensions.contains(fileURL.pathExtension.lowercased()) else {
                    continue
                }
                violations.append(fileURL)
            }
        }

        return NoImageAuditResult(violations: violations)
    }
}
