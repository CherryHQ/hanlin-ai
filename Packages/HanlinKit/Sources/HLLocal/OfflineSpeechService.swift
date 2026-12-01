import Foundation
#if canImport(Speech)
import Speech
#endif

/// On-device speech recognition capability check and offline request factory.
public enum OfflineSpeechService {
    public static func supportsOnDeviceRecognition(locale: Locale = .current) -> Bool {
        #if canImport(Speech)
        return SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
        #else
        return false
        #endif
    }

    #if canImport(Speech)
    public static func makeAudioBufferRequest(preferOnDevice: Bool, locale: Locale = .current) -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if preferOnDevice && supportsOnDeviceRecognition(locale: locale) {
            request.requiresOnDeviceRecognition = true
        }
        return request
    }
    #endif
}
