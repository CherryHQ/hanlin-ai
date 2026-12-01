import Foundation

/// Builds the same image request for interactive generation and capability checks.
public enum ImageGenerationRequest {
    public static func make(endpoint: URL, company: String, model: String, key: String, prompt: String,
                            textOutput: Bool = false, aspect: String = "square", negative: String = "", chinese: Bool = false) throws -> URLRequest {
        guard var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              ["https", "http"].contains(parts.scheme?.lowercased()), parts.host != nil else { throw URLError(.badURL) }
        let provider = company.uppercased()
        let ratio = aspect == "landscape" ? "16:9" : aspect == "portrait" ? "9:16" : "1:1"
        func size(_ landscape: String, _ portrait: String, _ square: String) -> String {
            switch aspect {
            case "landscape": return landscape
            case "portrait": return portrait
            default: return square
            }
        }
        var body: [String: Any] = ["model": model, "prompt": prompt]
        let dashScope = provider == "QWEN"
        if provider == "OPENROUTER" && textOutput {
            let path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !path.hasSuffix("/chat/completions") {
                let prefix = path.hasSuffix("/responses") ? String(path.dropLast("/responses".count)) : path
                parts.path = "/" + prefix + "/chat/completions"
            }
            body = ["model": model, "messages": [["role": "user", "content": prompt]],
                    "modalities": ["text", "image"], "image_config": ["aspect_ratio": ratio]]
        } else if provider == "GOOGLE" {
            let imagen = model.hasPrefix("imagen-")
            let url = try GeminiContent.modelURL(endpoint: endpoint, model: model, method: imagen ? "predict" : "generateContent")
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
            parts = components
            if imagen {
                body = ["instances": [["prompt": prompt]], "parameters": ["sampleCount": 1, "aspectRatio": ratio]]
            } else {
                body = ["contents": [["parts": [["text": prompt]]]],
                        "generationConfig": ["responseModalities": ["TEXT", "IMAGE"], "imageConfig": ["aspectRatio": ratio]]]
            }
        } else if dashScope {
            parts.path = "/api/v1/services/aigc/text2image/image-synthesis"
            let dimensions = model.contains("image")
                ? size("1472*1140", "1140*1472", "1328*1328") : size("1792*1024", "1024*1792", "1024*1024")
            var parameters: [String: Any] = ["n": 1, "size": dimensions]
            if !negative.isEmpty { parameters["negative_prompt"] = negative }
            body = ["model": model, "input": ["prompt": prompt], "parameters": parameters]
        } else {
            let suffix = provider == "OPENROUTER" ? "/images" : "/images/generations"
            let path = parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path
            if let old = ["/chat/completions", "/responses", "/messages"].first(where: { path.hasSuffix($0) }) {
                parts.path = String(path.dropLast(old.count)) + suffix
            } else if path.hasSuffix("/v1") || path.hasSuffix("/v1beta") {
                parts.path = path + suffix
            }
            switch provider {
            case "OPENROUTER":
                body["aspect_ratio"] = ratio
            case "ZHIPUAI", "HANLIN":
                body["size"] = size("1792x1024", "1024x1792", "1024x1024")
                if !negative.isEmpty { body["prompt"] = prompt + (chinese ? "；不要出现" : "; avoid ") + negative }
            case "SILICONCLOUD", "HANLIN_OPEN":
                if model.contains("Qwen-Image") {
                    if !model.contains("Qwen-Image-Edit") { body["image_size"] = size("1664x928", "928x1664", "1328x1328") }
                } else {
                    body["image_size"] = size("1280x720", "720x1280", "1024x1024")
                }
                body["batch_size"] = 1
                if !negative.isEmpty { body["negative_prompt"] = negative }
            case "OPENAI":
                body["n"] = 1
                body["size"] = size("1536x1024", "1024x1536", "1024x1024")
            case "XAI":
                body["n"] = 1
            case "MODELSCOPE":
                if !negative.isEmpty { body["negative_prompt"] = negative }
            default: break
            }
        }
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if provider == "GOOGLE" {
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        } else {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        if dashScope { request.setValue("enable", forHTTPHeaderField: "X-DashScope-Async") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}
