import Foundation

public struct PanicWiper {
    private let store: SQLiteStore
    private let keyStore: MasterKeyManaging
    private let defaultsSuiteName: String?

    public init(store: SQLiteStore, keyStore: MasterKeyManaging = KeychainMasterKeyStore(), defaultsSuiteName: String? = nil) {
        self.store = store
        self.keyStore = keyStore
        self.defaultsSuiteName = defaultsSuiteName
    }

    public func wipeEverything() throws {
        try store.wipeAll()

        let fileURL = store.databaseFileURL()
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: fileURL.appendingPathExtension("-wal"))
        try? FileManager.default.removeItem(at: fileURL.appendingPathExtension("-shm"))

        try keyStore.deleteKey()

        let defaults = defaultsSuiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        if let bundleID = Bundle.main.bundleIdentifier {
            defaults.removePersistentDomain(forName: bundleID)
        }
    }
}
