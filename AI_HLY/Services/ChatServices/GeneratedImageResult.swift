import Foundation
import UIKit
import HLModels

/// Resolve the image for both the chat UI and model capability checks.
enum GeneratedImageResult {
    static func image(from data: Data, company: String, key: String, endpoint: URL, queued: () -> Void = {}) async throws -> UIImage {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], object["error"] == nil else {
            throw URLError(.cannotParseResponse)
        }
        if company == "QWEN", let output = object["output"] as? [String: Any],
           let task = output["task_id"] as? String, !task.isEmpty {
            queued()
            guard let tasks = URL(string: "/api/v1/tasks/", relativeTo: endpoint)?.absoluteURL else { throw URLError(.badURL) }
            let url = tasks.appending(component: task)
            var request = URLRequest(url: url)
            request.setValue("Bearer "+key, forHTTPHeaderField: "Authorization")
            for _ in 0..<50 {
                try await Task.sleep(for: .seconds(2))
                let (body, response) = try await URLSession.shared.data(for: request)
                try check(response)
                let envelope = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                guard let state = envelope?["output"] as? [String: Any] else { throw URLError(.cannotParseResponse) }
                switch state["task_status"] as? String {
                case "SUCCEEDED": return try await decode(state["results"])
                case "PENDING", "RUNNING": continue
                default: throw URLError(.badServerResponse)
                }
            }
            throw URLError(.timedOut)
        }
        return try await load(ImageGenerationPayload.parse(object, company: company))
    }

    private static func decode(_ entries: Any?) async throws -> UIImage {
        try await load(ImageGenerationPayload.parse(["data": entries ?? []], company: "QWEN"))
    }

    private static func load(_ payload: ImageGenerationPayload) async throws -> UIImage {
        switch payload {
        case .bytes(let bytes):
            guard let image = UIImage(data: bytes) else { throw URLError(.cannotDecodeContentData) }
            return image
        case .url(let url):
            let (bytes, response) = try await URLSession.shared.data(from: url)
            try check(response)
            guard let image = UIImage(data: bytes) else { throw URLError(.cannotDecodeContentData) }
            return image
        }
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
    }
}
