import Foundation

/// Constructs dedicated speech requests and extracts their WAV responses.
public enum SpeechGeneration {
    public static func usesSpeechEndpoint(company: String, model: String, catalog: ModelCatalogStore = .shared) -> Bool {
        if let dedicated = catalog.entry(company: company, model: model)?.dedicatedSpeech { return dedicated }
        if company.uppercased() == "GOOGLE" { return model.hasPrefix("gemini-3.8-") && model.contains("-tts") }
        if company.uppercased() == "SILICONCLOUD" { return model == "FunAudioLLM/CosyVoice2-0.5B" }
        guard company.uppercased() == "OPENAI" else { return false }
        return model == "tts-1" || model.hasPrefix("tts-1-") ||
            model == "gpt-4o-mini-tts" || model.hasPrefix("gpt-4o-mini-tts-")
    }

    public static func request(endpoint: URL, key: String, company: String, model: String, text: String) throws -> URLRequest {
        guard var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false), parts.host != nil,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw URLError(.badURL) }
        let path = parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path
        let google = company.uppercased() == "GOOGLE"
        let target = google ? "/interactions" : "/audio/speech"
        let suffixes = google ? ["/openai/chat/completions", "/chat/completions", "/responses"] : ["/chat/completions", "/responses"]
        if let suffix = suffixes.first(where: { path.hasSuffix($0) }) {
            parts.path = String(path.dropLast(suffix.count)) + target
        } else if path.hasSuffix("/v1") || path.hasSuffix("/v1beta") {
            parts.path = path + target
        } else if !path.hasSuffix(target) { throw URLError(.unsupportedURL) }
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any]
        if google {
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            body = ["model": model, "input": [["type": "user_input", "content": [["type": "text", "text": text]]]],
                    "response_format": ["type": "audio", "mime_type": "audio/wav"],
                    "generation_config": ["speech_config": [["voice": "Kore"]]]]
        } else {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            let voice = company.uppercased() == "SILICONCLOUD" ? model + ":alex" : "alloy"
            body = ["model": model, "input": text, "voice": voice, "response_format": "wav"]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func waveData(response: Data, company: String) throws -> Data {
        guard company.uppercased() == "GOOGLE" else { return response }
        let object = try JSONSerialization.jsonObject(with: response) as? [String: Any]
        for step in (object?["steps"] as? [[String: Any]] ?? []).reversed() where step["type"] as? String == "model_output" {
            let audio = (step["content"] as? [[String: Any]])?.last { $0["type"] as? String == "audio" }
            if let raw = audio?["data"] as? String, let bytes = Data(base64Encoded: raw), !bytes.isEmpty { return bytes }
        }
        throw URLError(.cannotDecodeContentData)
    }
}
