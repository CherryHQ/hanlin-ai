import AVFoundation
import Foundation
import HLModels
import Testing

@Test func paddedAndFragmentedAudioFramesMakeOnePlayableWave() throws {
    let samples = Data((0..<480).map { UInt8($0 % 251) })
    let base64 = samples.base64EncodedString()
    var fragmented = StreamedAudio()
    for character in base64 { try fragmented.append(String(character)) }
    var paddedFrames = StreamedAudio()
    for offset in stride(from: 0, to: samples.count, by: 5) {
        try paddedFrames.append(samples[offset..<min(offset + 5, samples.count)].base64EncodedString())
    }
    let wav = try #require(try fragmented.waveFile())
    #expect(try paddedFrames.waveFile() == wav)
    #expect(Data(wav.dropFirst(44)) == samples)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: file) }
    try wav.write(to: file)
    let decoded = try AVAudioFile(forReading: file)
    #expect(decoded.length == 240)
    #expect(decoded.fileFormat.sampleRate == 24_000)
    #expect(decoded.fileFormat.channelCount == 1)
}

@Test func audioEvidenceRequiresCompleteSamplesAndTerminalEvent() throws {
    var evidence = ChatProbeEvidence(format: .chat)
    try evidence.consume(["choices": [["delta": ["audio": ["transcript": "hello"]]]]])
    #expect(!evidence.confirms(.audio))
    try evidence.consume(["choices": [["delta": ["audio": ["data": "AAE="]]]]])
    #expect(!evidence.confirms(.audio))
    try evidence.consume(["choices": [["delta": [:], "finish_reason": "stop"]]])
    #expect(evidence.confirms(.audio))
    var truncated = StreamedAudio()
    try truncated.append("AA")
    #expect(throws: URLError.self) { try truncated.waveFile() }
    var odd = StreamedAudio()
    try odd.append("AA==")
    #expect(throws: URLError.self) { try odd.waveFile() }
}

@Test func chatAudioAndDedicatedSpeechUseTheirOwnContracts() throws {
    let endpoint = try #require(URL(string: "https://fixture.example/proxy/v1/chat/completions?tenant=a"))
    for (company, voice, format) in [("OPENAI", "alloy", "pcm16"), ("OPENROUTER", "alloy", "pcm16"), ("QWEN", "Cherry", "wav")] {
        let probe = ChatCapabilityProbe(format: .chat, company: company, endpoint: endpoint, model: "audio-model", key: "fixture")
        let request = try probe.request(for: .audio, messages: [["role": "user", "content": "Hello"]])
        let bytes = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(body["audio"] as? [String: String] == ["voice": voice, "format": format])
    }
    let dedicated = try SpeechGeneration.request(endpoint: endpoint, key: "fixture", company: "OPENAI", model: "tts-1", text: "Read this.")
    #expect(dedicated.url?.absoluteString == "https://fixture.example/proxy/v1/audio/speech?tenant=a")
    let bytes = try #require(dedicated.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: String])
    #expect(body["input"] == "Read this.")
    #expect(body["response_format"] == "wav")
}

@Test func nativeSpeechUsesProviderVoiceAndReadsOnlyModelAudio() throws {
    let endpoint = try #require(URL(string: "https://fixture.example/proxy/v1beta/openai/chat/completions"))
    let request = try SpeechGeneration.request(endpoint: endpoint, key: "fixture", company: "GOOGLE", model: "gemini-3.8-flash-tts", text: "Hi")
    #expect(request.url?.path == "/proxy/v1beta/interactions")
    #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "fixture")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    let input = ["type": "user_input", "content": [["type": "audio", "data": "CAg="]]] as [String: Any]
    let output = ["type": "model_output", "content": [["type": "audio", "data": "AAE="]]] as [String: Any]
    let data = try JSONSerialization.data(withJSONObject: ["steps": [input, output]])
    #expect(try SpeechGeneration.waveData(response: data, company: "GOOGLE") == Data([0, 1]))
    let silicon = try SpeechGeneration.request(endpoint: endpoint, key: "fixture", company: "SILICONCLOUD", model: "FunAudioLLM/CosyVoice2-0.5B", text: "你好")
    let bytes = try #require(silicon.httpBody)
    let fields = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: String])
    #expect(fields["voice"] == "FunAudioLLM/CosyVoice2-0.5B:alex")
}
