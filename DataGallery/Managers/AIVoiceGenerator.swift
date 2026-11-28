import Foundation

enum AIVoiceProvider: String, CaseIterable, Identifiable {
    case freeVietnamese = "free_vi"
    case openAINova = "openai_nova"
    case openAIShimmer = "openai_shimmer"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .freeVietnamese: return "AI Miễn phí (Tiếng Việt - Không cần Key)"
        case .openAINova: return "OpenAI AI - Giọng nữ Nova (Cần API Key)"
        case .openAIShimmer: return "OpenAI AI - Giọng nữ Shimmer (Cần API Key)"
        }
    }

    var requiresOpenAIKey: Bool {
        self != .freeVietnamese
    }
}

enum AIVoiceError: LocalizedError {
    case emptyText
    case missingAPIKey
    case invalidURL
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .emptyText: return "Vui lòng nhập nội dung văn bản."
        case .missingAPIKey: return "Vui lòng nhập OpenAI API Key để sử dụng giọng OpenAI."
        case .invalidURL: return "Không tạo được đường dẫn yêu cầu."
        case .serverError(let msg): return msg
        }
    }
}

/// Tạo tệp âm thanh giọng nói AI (.mp3) từ văn bản
struct AIVoiceGenerator {
    static func generateAudioData(
        text: String,
        provider: AIVoiceProvider,
        openAIKey: String
    ) async throws -> Data {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw AIVoiceError.emptyText }

        switch provider {
        case .freeVietnamese:
            return try await generateFreeVietnameseTTS(text: cleaned)
        case .openAINova:
            return try await generateOpenAITTS(text: cleaned, voice: "nova", apiKey: openAIKey)
        case .openAIShimmer:
            return try await generateOpenAITTS(text: cleaned, voice: "shimmer", apiKey: openAIKey)
        }
    }

    private static func generateFreeVietnameseTTS(text: String) async throws -> Data {
        let chunks = splitTextIntoChunks(text, maxLength: 170)
        var combinedData = Data()

        for chunk in chunks {
            guard let encoded = chunk.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://translate.google.com/translate_tts?ie=UTF-8&q=\(encoded)&tl=vi&client=tw-ob") else {
                throw AIVoiceError.invalidURL
            }

            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            if let httpResp = response as? HTTPURLResponse, !(200...299).contains(httpResp.statusCode) {
                throw AIVoiceError.serverError("Máy chủ TTS trả về mã lỗi \(httpResp.statusCode).")
            }
            guard !data.isEmpty else {
                throw AIVoiceError.serverError("Không nhận được dữ liệu âm thanh.")
            }
            combinedData.append(data)
        }

        return combinedData
    }

    private static func generateOpenAITTS(text: String, voice: String, apiKey: String) async throws -> Data {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw AIVoiceError.missingAPIKey }
        guard let url = URL(string: "https://api.openai.com/v1/audio/speech") else {
            throw AIVoiceError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": "tts-1",
            "input": text,
            "voice": voice,
            "response_format": "mp3"
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let httpResp = response as? HTTPURLResponse, !(200...299).contains(httpResp.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "Mã lỗi \(httpResp.statusCode)"
            throw AIVoiceError.serverError("OpenAI TTS lỗi: \(msg)")
        }
        return data
    }

    private static func splitTextIntoChunks(_ text: String, maxLength: Int) -> [String] {
        if text.count <= maxLength { return [text] }

        var chunks: [String] = []
        var current = ""
        let words = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }

        for word in words {
            if current.isEmpty {
                current = word
            } else if current.count + 1 + word.count <= maxLength {
                current += " " + word
            } else {
                chunks.append(current)
                current = word
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }
}
