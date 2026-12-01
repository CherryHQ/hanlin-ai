import AVFoundation
import HLModels

enum SpeechGenerationService {
    static func asset(endpoint: URL, key: String, company: String, model: String, displayName: String, text: String) async throws -> AudioAsset {
        let request = try SpeechGeneration.request(endpoint: endpoint, key: key, company: company, model: model, text: text)
        let (body, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "Speech", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        let data = try SpeechGeneration.waveData(response: body, company: company)
        let player = try AVAudioPlayer(data: data)
        guard player.duration > 0 else { throw URLError(.cannotDecodeContentData) }
        return AudioAsset(data: data, fileName: "audio_\(UUID().uuidString).wav", fileType: "wav",
                          modelName: displayName, duration: player.duration)
    }
}
