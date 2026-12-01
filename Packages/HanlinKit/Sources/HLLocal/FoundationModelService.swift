import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum HLLocalError: LocalizedError, Equatable, Sendable {
    case unavailable(String)
    case emptyOutput

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason
        case .emptyOutput: "On-device model returned an empty response."
        }
    }
}

/// On-device Apple Foundation Models wrapper (iOS 26+ / macOS 26+).
public enum FoundationModelService {
    public static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return true
            }
        }
        #endif
        return false
    }

    public static var availabilityDescription: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return "Apple Foundation Models 可用"
            case .unavailable(let reason):
                return "端侧模型暂不可用：\(String(describing: reason))"
            @unknown default:
                return "端侧模型状态未知"
            }
        }
        #endif
        return "需要 iOS 26 及支持 Apple Intelligence 的设备"
    }

    public static func generate(prompt: String, instructions: String? = nil) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else {
                throw HLLocalError.unavailable(availabilityDescription)
            }
            let session: LanguageModelSession
            if let instructions, !instructions.isEmpty {
                session = LanguageModelSession(instructions: instructions)
            } else {
                session = LanguageModelSession()
            }
            let response = try await session.respond(to: prompt)
            let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw HLLocalError.emptyOutput }
            return text
        }
        #endif
        throw HLLocalError.unavailable(availabilityDescription)
    }

    public static func stream(prompt: String, instructions: String? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                #if canImport(FoundationModels)
                if #available(iOS 26.0, macOS 26.0, *) {
                    do {
                        guard case .available = SystemLanguageModel.default.availability else {
                            throw HLLocalError.unavailable(availabilityDescription)
                        }
                        let session: LanguageModelSession
                        if let instructions, !instructions.isEmpty {
                            session = LanguageModelSession(instructions: instructions)
                        } else {
                            session = LanguageModelSession()
                        }
                        var emitted = ""
                        for try await snapshot in session.streamResponse(to: prompt) {
                            let current = snapshot.content
                            if current.hasPrefix(emitted) {
                                let delta = String(current.dropFirst(emitted.count))
                                if !delta.isEmpty {
                                    continuation.yield(delta)
                                }
                            } else if !current.isEmpty {
                                continuation.yield(current)
                            }
                            emitted = current
                        }
                        continuation.finish()
                        return
                    } catch {
                        continuation.finish(throwing: error)
                        return
                    }
                }
                #endif
                continuation.finish(throwing: HLLocalError.unavailable(availabilityDescription))
            }
        }
    }
}
