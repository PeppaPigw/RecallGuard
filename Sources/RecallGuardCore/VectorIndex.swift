import Foundation

public struct VectorRecord: Sendable {
    public var entityID: UUID
    public var vector: [Double]
    public var modelVersion: String
    public var updatedAt: Date

    public init(entityID: UUID, vector: [Double], modelVersion: String, updatedAt: Date = Date()) {
        self.entityID = entityID
        self.vector = vector
        self.modelVersion = modelVersion
        self.updatedAt = updatedAt
    }
}

public protocol VectorStore: Sendable {
    func upsert(_ record: VectorRecord) async
    func topK(vector: [Double], k: Int, modelVersion: String) async -> [(UUID, Double)]
    func remove(entityID: UUID) async
}

public actor InMemoryVectorStore: VectorStore {
    private var records: [UUID: VectorRecord]

    public init() {
        records = [:]
    }

    public func upsert(_ record: VectorRecord) async {
        records[record.entityID] = record
    }

    public func topK(vector: [Double], k: Int, modelVersion: String) async -> [(UUID, Double)] {
        let filtered = records.values.filter { $0.modelVersion == modelVersion }
        let scored = filtered.map { record in
            (record.entityID, cosineSimilarity(lhs: vector, rhs: record.vector))
        }
        return scored
            .sorted { $0.1 > $1.1 }
            .prefix(k)
            .map { $0 }
    }

    public func remove(entityID: UUID) async {
        records.removeValue(forKey: entityID)
    }

    private func cosineSimilarity(lhs: [Double], rhs: [Double]) -> Double {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 0 }

        var dot = 0.0
        var leftNorm = 0.0
        var rightNorm = 0.0

        for index in lhs.indices {
            dot += lhs[index] * rhs[index]
            leftNorm += lhs[index] * lhs[index]
            rightNorm += rhs[index] * rhs[index]
        }

        guard leftNorm > 0, rightNorm > 0 else {
            return 0
        }

        return dot / (sqrt(leftNorm) * sqrt(rightNorm))
    }
}

public struct HybridRetrievalResult: Sendable {
    public var slices: [TimeSlice]
    public var citations: [Citation]
}

public protocol SliceIDLookup: Sendable {
    func slices(for ids: [UUID]) throws -> [TimeSlice]
}

public struct HybridRetriever {
    private let searcher: SliceSearcher
    private let lookup: SliceIDLookup
    private let embeddingsProvider: EmbeddingsProvider
    private let vectorStore: VectorStore

    public init(searcher: SliceSearcher, lookup: SliceIDLookup, embeddingsProvider: EmbeddingsProvider, vectorStore: VectorStore) {
        self.searcher = searcher
        self.lookup = lookup
        self.embeddingsProvider = embeddingsProvider
        self.vectorStore = vectorStore
    }

    public func retrieve(filter: SliceSearchFilter, topK: Int = 8) async throws -> HybridRetrievalResult {
        let lexical = try searcher.search(filter: filter)
        let queryEmbedding = try await embeddingsProvider.embed(text: filter.query)
        let reranked = await vectorStore.topK(vector: queryEmbedding, k: max(3, topK), modelVersion: embeddingsProvider.modelVersion)
        let ids = Array(Set(lexical.map(\.id) + reranked.map(\.0))).prefix(topK)

        let slices = try lookup.slices(for: Array(ids))
        let citations = slices.map { slice in
            Citation(entityID: slice.id, tsStart: slice.tsStart, tsEnd: slice.tsEnd, app: slice.frontApp.name, sessionTitle: slice.window.title)
        }

        return HybridRetrievalResult(slices: slices, citations: citations)
    }
}
