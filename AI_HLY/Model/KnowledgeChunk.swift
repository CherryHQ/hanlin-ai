//
//  KnowledgeChunk.swift
//  AI_Hanlin
//
//  Created by 哆啦好多梦 on 28/3/25.
//
import Foundation
import SwiftData
import HLModels

@Model
class KnowledgeChunk {
    var id: UUID = UUID()
    var text: String?   // 这个切片的具体文本内容
    var vectorGeneration: UUID?
    var vectorRow: Int?
    var vectorData: Data?  // 向量表示
    @Relationship(inverse: \KnowledgeRecords.chunks)
    var knowledgeRecord: KnowledgeRecords?  // 用于标识所属的 KnowledgeRecords

    init(text: String, vectorRow: Int, vectorGeneration: UUID? = nil, knowledgeRecord: KnowledgeRecords) {
        self.text = text
        self.vectorGeneration = vectorGeneration
        self.vectorRow = vectorRow
        self.knowledgeRecord = knowledgeRecord
    }

    func getVector() -> [Float]? {
        guard let data = vectorData else { return nil }
        return Embeddings.decodeStoredVector(data)
    }
}
