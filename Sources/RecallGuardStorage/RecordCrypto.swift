import CryptoKit
import Foundation

public enum RecordCryptoError: Error {
    case invalidCiphertext
}

public struct RecordCrypto: Sendable {
    private let key: SymmetricKey

    public init(masterKey: Data) {
        key = SymmetricKey(data: masterKey)
    }

    public func encryptString(_ plaintext: String) throws -> String {
        let data = Data(plaintext.utf8)
        let sealed = try AES.GCM.seal(data, using: key)
        guard let combined = sealed.combined else {
            throw RecordCryptoError.invalidCiphertext
        }
        return combined.base64EncodedString()
    }

    public func decryptString(_ encodedCiphertext: String) throws -> String {
        guard let data = Data(base64Encoded: encodedCiphertext) else {
            throw RecordCryptoError.invalidCiphertext
        }
        let box = try AES.GCM.SealedBox(combined: data)
        let plaintext = try AES.GCM.open(box, using: key)
        return String(decoding: plaintext, as: UTF8.self)
    }
}
