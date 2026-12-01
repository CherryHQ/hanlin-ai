import Foundation
import Testing
import HLModels

@Test func imageRequestsPreserveOriginAndProviderRoutes() throws {
    let endpoint = try #require(URL(string: "https://fixture.example/v1/chat/completions?tenant=abc"))
    for (company, model, path) in [
        ("OPENAI", "gpt-image-1", "/v1/images/generations"),
        ("OPENROUTER", "org/model", "/v1/images"),
        ("SILICONCLOUD", "Qwen/Qwen-Image", "/v1/images/generations"),
        ("QWEN", "wanx2.1-t2i-turbo", "/api/v1/services/aigc/text2image/image-synthesis"),
        ("GOOGLE", "imagen-4", "/v1/models/imagen-4:predict"),
        ("GOOGLE", "gemini-image", "/v1/models/gemini-image:generateContent")
    ] {
        let request = try ImageGenerationRequest.make(endpoint: endpoint, company: company, model: model,
                                                      key: "fixture", prompt: "cloud", aspect: "landscape")
        #expect(request.url?.path == path)
        #expect(request.url?.host == endpoint.host)
        #expect(request.url?.query == "tenant=abc")
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        if company == "GOOGLE" {
            #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "fixture")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(body[model.hasPrefix("imagen") ? "instances" : "contents"] != nil)
        } else {
            #expect(body["model"] as? String == model)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        }
        if company == "OPENROUTER" { #expect(body["aspect_ratio"] as? String == "16:9") }
        if company == "OPENAI" { #expect(body["size"] as? String == "1536x1024") }
        if company == "SILICONCLOUD" { #expect(body["image_size"] as? String == "1664x928") }
        if company == "QWEN" { #expect(request.value(forHTTPHeaderField: "X-DashScope-Async") == "enable") }
    }
}

@Test func readsFinalImageAcrossProviderEnvelopes() throws {
    let bytes = Data([1, 2, 3])
    let encoded = bytes.base64EncodedString()
    let parts: [[String: Any]] = [
        ["thought": true, "inlineData": ["mimeType": "image/png", "data": "Cg=="]],
        ["text": "description"],
        ["inlineData": ["mimeType": "image/png", "data": encoded]]
    ]
    #expect(try ImageGenerationPayload.parse(["candidates": [["content": ["parts": parts]]]], company: "GOOGLE") == .bytes(bytes))
    #expect(try ImageGenerationPayload.parse(["predictions": [["bytesBase64Encoded": encoded]]], company: "GOOGLE") == .bytes(bytes))
    #expect(try ImageGenerationPayload.parse(["data": [["b64_json": encoded]]], company: "OPENROUTER") == .bytes(bytes))
    let url = try #require(URL(string: "https://fixture.example/image.png"))
    #expect(try ImageGenerationPayload.parse(["images": [["url": url.absoluteString]]], company: "SILICONCLOUD") == .url(url))
    #expect(throws: URLError.self) {
        try ImageGenerationPayload.parse(["candidates": [["content": ["parts": [["text": "no image"]]]]]], company: "GOOGLE")
    }
}

@Test func openRouterMixedOutputUsesChatAndDecodesInlineImage() throws {
    let endpoint = try #require(URL(string: "https://fixture.example/api/v1/responses"))
    let request = try ImageGenerationRequest.make(endpoint: endpoint, company: "OPENROUTER", model: "org/mixed", key: "fixture",
                                                  prompt: "a cloud", textOutput: true)
    #expect(request.url?.path == "/api/v1/chat/completions")
    let data = try #require(request.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(body["modalities"] as? [String] == ["text", "image"])
    let message = ["images": [["image_url": ["url": "data:image/png;base64,AQID"]]]]
    #expect(try ImageGenerationPayload.parse(["choices": [["message": message]]], company: "OPENROUTER") == .bytes(Data([1, 2, 3])))
}
