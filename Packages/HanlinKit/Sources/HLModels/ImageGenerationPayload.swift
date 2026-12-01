import Foundation

public enum ImageGenerationPayload: Equatable, Sendable {
    case bytes(Data)
    case url(URL)

    public static func parse(_ object: [String: Any], company: String) throws -> Self {
        guard object["error"] == nil else { throw URLError(.badServerResponse) }
        var base64: String?
        if company == "OPENROUTER", let choices = object["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any], let images = message["images"] as? [[String: Any]],
           let source = images.first?["image_url"] as? [String: Any], let raw = source["url"] as? String {
            if raw.hasPrefix("data:image/"), let comma = raw.firstIndex(of: ","), raw[..<comma].hasSuffix(";base64") {
                base64 = String(raw[raw.index(after: comma)...])
            } else if let url = URL(string: raw), ["https", "http"].contains(url.scheme?.lowercased()), url.host != nil {
                return .url(url)
            }
        } else if company == "GOOGLE" {
            if let predictions = object["predictions"] as? [[String: Any]] {
                base64 = predictions.first?["bytesBase64Encoded"] as? String
            } else if let candidates = object["candidates"] as? [[String: Any]],
                      let content = candidates.first?["content"] as? [String: Any],
                      let parts = content["parts"] as? [[String: Any]] {
                for part in parts where part["thought"] as? Bool != true {
                    guard let inline = part["inlineData"] as? [String: Any],
                          (inline["mimeType"] as? String)?.hasPrefix("image/") == true else { continue }
                    base64 = inline["data"] as? String
                    if base64 != nil { break }
                }
            }
        } else if let entries = (object["data"] ?? object["images"]) as? [[String: Any]], let entry = entries.first {
            base64 = entry["b64_json"] as? String
            if base64 == nil, let raw = entry["url"] as? String, let url = URL(string: raw),
               ["https", "http"].contains(url.scheme?.lowercased()), url.host != nil { return .url(url) }
        }
        guard let base64, let bytes = Data(base64Encoded: base64), !bytes.isEmpty else { throw URLError(.cannotDecodeContentData) }
        return .bytes(bytes)
    }
}
