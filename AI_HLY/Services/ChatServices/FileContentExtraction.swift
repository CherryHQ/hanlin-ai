//
//  FileContentExtraction.swift
//  AI_HLY
//
//  Created by 哆啦好多梦 on 8/2/25.
//

import Foundation
import HLDocuments

private struct FileExtractionError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// 提取 XLSX 文件的文本内容
func extractXLSXContent(from fileURL: URL) throws -> String {
    let archive = try ZipReader(url: fileURL)
    let workbook = try archive.spreadsheetWorkbook()
    var extractedText = ""
    for sheet in workbook.sheets {
        try workbook.rows(in: sheet) { row in
            for cell in row {
                if let value = cell.value { extractedText += value + "\t" }
            }
            extractedText += "\n"
        }
    }
    return extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// 从 PPTX 文件中提取幻灯片文本内容，并按照幻灯片顺序排序
func extractPPTXContent(from fileURL: URL) throws -> String {
    let archive = try ZipReader(url: fileURL)
    
    return try PresentationDocument.text(read: { try archive.partData($0) })
}

/// 截断过长的内容以防止内存问题和 UI 崩溃
/// - Parameters:
///   - content: 原始内容
///   - maxLength: 最大字符长度（默认 100,000 字符）
/// - Returns: 截断后的内容（如果超长会添加提示信息）
func truncateContent(_ content: String, maxLength: Int = 100_000) -> String {
    if content.count <= maxLength {
        return content
    }

    let truncated = String(content.prefix(maxLength))
    let warningMessage = "\n\n⚠️ 内容已截断（原文件约 \(content.count.formatted()) 字符，已截取前 \(maxLength.formatted()) 字符）"
    return truncated + warningMessage
}

/// 根据传入文件的 URL 异步提取文本内容
/// 支持的格式包括：.pdf, .docx, .xlsx, .pptx 以及纯文本格式（例如：.csv, .py, .txt, .md, .json, .log, .html）
func extractContent(from fileURL: URL) async throws -> String {
    // 尝试访问安全范围资源
    var didAccess = false
    if fileURL.startAccessingSecurityScopedResource() {
        didAccess = true
    }
    defer {
        if didAccess {
            fileURL.stopAccessingSecurityScopedResource()
        }
    }
    
    // 检查文件是否存在
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
        throw FileExtractionError(message: "文件不存在: \(fileURL.path)")
    }
    
    let fileExtension = fileURL.pathExtension.lowercased()
    
    switch fileExtension {
    // 纯文本文件：CSV、PY、TXT、MD、JSON、LOG、HTML
    case "html":
        return try truncateContent(HTMLDocument(data: Data(contentsOf: fileURL)).content)

    case "csv", "py", "txt", "md", "json", "log":
        let content = try await Task.detached {
            return try String(contentsOf: fileURL, encoding: .utf8)
        }.value
        return truncateContent(content)

    case "pdf":
        return try await truncateContent(PDFTextExtraction.text(from: fileURL))

    case "docx":
        let content = try await Task.detached {
            let archive = try ZipReader(url: fileURL)
            return try WordDocument.text(fromDocumentXML: archive.partData("word/document.xml"))
        }.value
        return truncateContent(content)

    case "xlsx":
        let content = try await Task.detached {
            return try extractXLSXContent(from: fileURL)
        }.value
        return truncateContent(content)

    case "pptx":
        let content = try await Task.detached {
            return try extractPPTXContent(from: fileURL)
        }.value
        return truncateContent(content)

    default:
        throw FileExtractionError(message: "不支持的文件类型：\(fileExtension)")
    }
}

extension ZipReader {
    func spreadsheetWorkbook() throws -> SpreadsheetWorkbook {
        try SpreadsheetWorkbook { try partData($0) }
    }
}
