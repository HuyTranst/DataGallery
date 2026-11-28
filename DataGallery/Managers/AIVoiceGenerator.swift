import Foundation
import CryptoKit

enum AIVoiceProvider: String, CaseIterable, Identifiable {
    case edgeHoaiMy = "edge_hoaimy"
    case edgeNamMinh = "edge_namminh"
    case freeVietnamese = "free_vi"
    case openAINova = "openai_nova"
    case openAIShimmer = "openai_shimmer"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .edgeHoaiMy: return "AI Nữ Hoài Mỹ Neural (Miễn phí - Giống người thật)"
        case .edgeNamMinh: return "AI Nam Minh Neural (Miễn phí - Giống người thật)"
        case .freeVietnamese: return "AI Google Tiếng Việt (Miễn phí - Dự phòng)"
        case .openAINova: return "OpenAI AI - Giọng nữ Nova (Cần API Key)"
        case .openAIShimmer: return "OpenAI AI - Giọng nữ Shimmer (Cần API Key)"
        }
    }

    var requiresOpenAIKey: Bool {
        self == .openAINova || self == .openAIShimmer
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
        case .edgeHoaiMy:
            do {
                return try await generateEdgeNeuralTTS(text: cleaned, voiceName: "vi-VN-HoaiMyNeural", rate: "-5%", pitch: "+2Hz")
            } catch {
                // Tự động dự phòng sang Google TTS nếu WebSocket bị chặn
                return try await generateFreeVietnameseTTS(text: cleaned)
            }
        case .edgeNamMinh:
            do {
                return try await generateEdgeNeuralTTS(text: cleaned, voiceName: "vi-VN-NamMinhNeural", rate: "-3%", pitch: "+0Hz")
            } catch {
                return try await generateFreeVietnameseTTS(text: cleaned)
            }
        case .freeVietnamese:
            return try await generateFreeVietnameseTTS(text: cleaned)
        case .openAINova:
            return try await generateOpenAITTS(text: cleaned, voice: "nova", apiKey: openAIKey)
        case .openAIShimmer:
            return try await generateOpenAITTS(text: cleaned, voice: "shimmer", apiKey: openAIKey)
        }
    }

    // MARK: - Microsoft Edge Neural TTS (Miễn phí, giọng Neural giống người thật)

    private static func generateEdgeNeuralTTS(
        text: String,
        voiceName: String,
        rate: String,
        pitch: String
    ) async throws -> Data {
        let trustedToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
        let winEpoch: Double = 11644473600
        let rawTicks = Int64((Date().timeIntervalSince1970 + winEpoch) * 10_000_000)
        let roundedTicks = rawTicks - (rawTicks % 3_000_000_000)
        let secString = "\(roundedTicks)\(trustedToken)"
        let secHash = SHA256.hash(data: Data(secString.utf8))
            .map { String(format: "%02X", $0) }
            .joined()

        let connectionId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let urlStr = "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1?TrustedClientToken=\(trustedToken)&Sec-MS-GEC=\(secHash)&Sec-MS-GEC-Version=1-130.0.2849.68&ConnectionId=\(connectionId)"

        guard let url = URL(string: urlStr) else {
            throw AIVoiceError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36 Edg/130.0.0.0", forHTTPHeaderField: "User-Agent")

        let session = URLSession(configuration: .ephemeral)
        let wsTask = session.webSocketTask(with: request)
        wsTask.resume()
        defer {
            wsTask.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }

        let timestamp = isoTimestamp()
        let configPayload = "X-Timestamp:\(timestamp)\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n{\"context\":{\"synthesis\":{\"audio\":{\"metadataoptions\":{\"sentenceBoundaryEnabled\":\"false\",\"wordBoundaryEnabled\":\"false\"},\"outputFormat\":\"audio-24khz-48kbitrate-mono-mp3\"}}}}"
        try await wsTask.send(.string(configPayload))

        let requestId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let escapedText = xmlEscape(text)
        let ssml = "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='vi-VN'><voice name='\(voiceName)'><prosody pitch='\(pitch)' rate='\(rate)' volume='+0%'>\(escapedText)</prosody></voice></speak>"
        let ssmlPayload = "X-RequestId:\(requestId)\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:\(timestamp)\r\nPath:ssml\r\n\r\n\(ssml)"
        try await wsTask.send(.string(ssmlPayload))

        var audioData = Data()
        while true {
            let message = try await wsTask.receive()
            switch message {
            case .data(let data):
                if data.count > 2 {
                    let headerLen = Int(data[0]) << 8 | Int(data[1])
                    let headerEnd = 2 + headerLen
                    if data.count > headerEnd {
                        let headerData = data[2..<headerEnd]
                        let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                        if headerStr.contains("Path:audio") {
                            audioData.append(data[headerEnd...])
                        }
                    }
                }
            case .string(let str):
                if str.contains("Path:turn.end") {
                    if audioData.isEmpty {
                        throw AIVoiceError.serverError("Edge TTS không trả về dữ liệu âm thanh.")
                    }
                    return audioData
                }
            @unknown default:
                break
            }
        }
    }

    private static func isoTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(abbreviation: "GMT")
        formatter.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return formatter.string(from: Date())
    }

    private static func xmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    // MARK: - Google TTS (Fallback miễn phí)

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

    // MARK: - OpenAI TTS (Tùy chọn nếu có Key)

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
