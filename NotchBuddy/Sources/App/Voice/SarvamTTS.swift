#if !APPSTORE
import Foundation

// MARK: - SarvamTTS
//
// Optional voice for Coucou's answers (Settings → Voice → Sarvam): Sarvam AI's Bulbul
// model, natural in Indian English and Hindi, with the user's own API key stored in the
// Keychain ("sarvam-api-key"). Network only to api.sarvam.ai, only while Coucou speaks.
// Any failure (no key, network, quota, a language Sarvam doesn't speak) returns nil and
// VoiceSpeaker uses the Mac voice for that sentence.

@MainActor
final class SarvamTTS {
    static let shared = SarvamTTS()

    static let keyName = "sarvam-api-key"
    private static let model = "bulbul:v4-flash"   // latest, fastest and cheapest Bulbul
    private static let endpoint = URL(string: "https://api.sarvam.ai/text-to-speech")!

    static var isActive: Bool {
        VoiceSettings.ttsEngine == "sarvam" && KeychainStore.shared.get(keyName) != nil
    }

    /// Bulbul v4-flash personas (name_language_style) for Settings → Voice → Female / Male:
    /// the "conversational" Indian English ones, closest to an assistant.
    nonisolated static func speaker(for gender: String) -> String {
        gender == "male" ? "dev_en_conversational" : "simran_en_conversation"
    }

    /// MP3 for one sentence, or nil → Mac voice instead.
    func audio(for text: String) async -> Data? {
        guard let key = KeychainStore.shared.get(Self.keyName),
              VoiceSettings.language == "en" else { return nil }   // the personas are English
        var req = URLRequest(url: Self.endpoint, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "api-subscription-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "text": String(text.prefix(2500)),
            "language_code": "en-IN",
            "speaker": Self.speaker(for: VoiceSettings.elevenGender),
            "model": Self.model,
            "speech_sample_rate": 24000,
            "output_audio_codec": "mp3",
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else {
            appendAppLog("nb.log", "[Voice] Sarvam unreachable, Mac voice used")
            return nil
        }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["audios"] as? [String])?.first,
              let audio = Data(base64Encoded: first), !audio.isEmpty else {
            appendAppLog("nb.log", "[Voice] Sarvam request failed (HTTP \(status)), Mac voice used")
            return nil
        }
        return audio
    }
}
#endif
