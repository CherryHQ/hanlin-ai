//
//  KnowledgeAPI.swift
//  AI_Hanlin
//
//  Created by 哆啦好多梦 on 29/3/25.
//

import Foundation
import HLModels

// MARK: - 嵌入生成函数
func generateEmbeddings(
    for texts: [String],
    modelName: String,
    apiKey: String,
    apiURL: String,
    dimensions: Int?
) async throws -> [[Float]] {
    guard let url = URL(string: apiURL) else {
        throw URLError(.badURL)
    }
    
    let request = try EmbeddingBatch.request(endpoint: url, key: apiKey, model: modelName, texts: texts, dimensions: dimensions)
    let (data, response) = try await URLSession.shared.data(for: request)
    
    guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
        let code = (response as? HTTPURLResponse)?.statusCode ?? -999
        let message = String(data: data, encoding: .utf8) ?? "Unknown error"
        throw NSError(domain: "EmbeddingAPI",
                      code: code,
                      userInfo: [NSLocalizedDescriptionKey: message])
    }
    
    return try EmbeddingBatch.decode(data, count: texts.count)
}

func knowledgeVectors(for texts: [String], model: EmbeddingModel, key: String?, workspaceHost: String? = nil) async throws -> [[Float]] {
    if model.isDeviceModel { return try await DeviceKnowledgeEmbedding.vectors(texts, model: model.name) }
    guard let key, !key.isEmpty else { throw URLError(.userAuthenticationRequired) }
    if model.company == EmbeddingDirectory.zhipu.rawValue {
        return try await EmbeddingBatch.zhipuVectors(texts: texts, model: model.name, key: key, dimensions: model.dimension)
    }
    if model.company == EmbeddingDirectory.bailian.rawValue {
        guard model.matchesEmbeddingWorkspace(workspaceHost) else {
            throw NSError(domain: "EmbeddingAPI", code: -5, userInfo: [NSLocalizedDescriptionKey: String(localized: "请重新选择当前百炼工作空间的向量模型。")])
        }
        return try await EmbeddingBatch.bailianVectors(texts: texts, model: model.name, key: key, workspace: model.bailianWorkspace, dimensions: model.dimension)
    }
    if model.company == EmbeddingDirectory.qianfan.rawValue {
        return try await EmbeddingBatch.qianfanVectors(texts: texts, model: model.name, key: key)
    }
    if model.company == EmbeddingDirectory.gemini.rawValue {
        return try await GeminiEmbeddingService.shared.vectors(texts: texts, model: model.name, key: key)
    }
    return try await generateEmbeddings(for: texts, modelName: model.name, apiKey: key, apiURL: model.requestURL,
                                        dimensions: model.name == "BAAI/bge-m3" ? nil : model.dimension)
}

/// Legacy chunks still carry their original Float bytes. New records reference device-only matrices.
func knowledgeMatrix(for record: KnowledgeRecords, chunks: [KnowledgeChunk], model: EmbeddingModel,
                     cache: KnowledgeVectorFile = .local) async throws -> KnowledgeVectorFile.Matrix? {
    guard let generation = record.vectorGeneration, record.isEmbedding,
          record.vectorRowCount == chunks.count, !chunks.isEmpty else { return nil }
    func orderedTexts(_ rows: [KnowledgeChunk]) -> [String]? {
        guard rows.count == record.vectorRowCount else { return nil }
        var ordered = [String?](repeating: nil, count: rows.count)
        for chunk in rows {
            guard let row = chunk.vectorRow, ordered.indices.contains(row), ordered[row] == nil,
                  let text = chunk.text,
                  record.taggedVectorRows ? chunk.vectorGeneration == generation : chunk.vectorGeneration == nil else { return nil }
            ordered[row] = text
        }
        return ordered.compactMap { $0 }
    }
    guard let texts = orderedTexts(chunks) else { return nil }
    if let matrix = try? cache.load(generation), matrix.count == chunks.count { return matrix }
    guard model.isDeviceModel, record.embeddingModelKey == model.vectorSpaceKey else { return nil }
    let vectors = try await knowledgeVectors(for: texts, model: model, key: nil)
    try Task.checkCancellation()
    guard record.vectorGeneration == generation, record.isEmbedding, record.embeddingModelKey == model.vectorSpaceKey,
          let currentRows = record.chunks, orderedTexts(currentRows) == texts else { return nil }
    try cache.save(vectors, id: generation)
    return try cache.load(generation)
}
