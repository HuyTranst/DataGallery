import Foundation
import AVFoundation

/// Điều khiển chuyển văn bản thành giọng nói nữ dịu dàng và phát ngẫu nhiên theo thời lượng video (song song với nhạc/video)
final class VoiceOverlayController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isSpeaking: Bool = false

    private let synthesizer = AVSpeechSynthesizer()
    private var scheduleTimer: Timer?
    private var isActiveSession: Bool = false
    private var currentText: String = ""
    private var videoDuration: Double = 10.0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Kích hoạt phát giọng nói ngẫu nhiên trong lúc video đang chạy
    func startRandomSchedule(text: String, videoDuration: Double) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            stop()
            return
        }

        configureAudioSessionForMixing()
        self.currentText = cleaned
        self.videoDuration = max(videoDuration, 3.0)
        self.isActiveSession = true

        // Phát lần đầu sau một khoảng trễ ngẫu nhiên ngắn (0.5s - 2.5s)
        scheduleNextUtterance(initialDelay: Double.random(in: 0.5...min(2.5, max(0.8, self.videoDuration * 0.3))))
    }

    /// Dừng ngay lập tức việc đọc và hủy lịch hẹn
    func stop() {
        isActiveSession = false
        scheduleTimer?.invalidate()
        scheduleTimer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
    }

    /// Nghe thử ngay lập tức
    func previewSpeak(text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        configureAudioSessionForMixing()
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        speakUtterance(text: pickRandomSegment(from: cleaned))
    }

    private func scheduleNextUtterance(initialDelay: Double? = nil) {
        scheduleTimer?.invalidate()
        guard isActiveSession else { return }

        // Tính khoảng nghỉ ngẫu nhiên theo thời lượng video để phân bố tự nhiên
        let delay: Double
        if let initialDelay {
            delay = initialDelay
        } else {
            let maxGap = min(12.0, max(3.5, videoDuration * 0.45))
            let minGap = min(2.0, maxGap * 0.4)
            delay = Double.random(in: minGap...maxGap)
        }

        scheduleTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, self.isActiveSession else { return }
            if !self.synthesizer.isSpeaking {
                let segment = self.pickRandomSegment(from: self.currentText)
                self.speakUtterance(text: segment)
            } else {
                self.scheduleNextUtterance(initialDelay: 1.5)
            }
        }
    }

    private func pickRandomSegment(from text: String) -> String {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if lines.count > 1, let randomLine = lines.randomElement() {
            return randomLine
        }
        return text
    }

    private func speakUtterance(text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = selectGentleFemaleVietnameseVoice()
        // Tốc độ chậm nhẹ & cao độ dịu dàng
        utterance.rate = 0.45
        utterance.pitchMultiplier = 1.08
        utterance.volume = 1.0
        utterance.preUtteranceDelay = 0.05
        utterance.postUtteranceDelay = 0.1

        DispatchQueue.main.async {
            self.isSpeaking = true
        }
        synthesizer.speak(utterance)
    }

    private func selectGentleFemaleVietnameseVoice() -> AVSpeechSynthesisVoice? {
        let viVoices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix("vi")
        }
        if let femaleVoice = viVoices.first(where: { $0.gender == .female }) {
            return femaleVoice
        }
        if let linhVoice = viVoices.first(where: { $0.name.localizedCaseInsensitiveContains("Linh") }) {
            return linhVoice
        }
        return viVoices.first ?? AVSpeechSynthesisVoice(language: "vi-VN")
    }

    private func configureAudioSessionForMixing() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    // MARK: - AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
        if isActiveSession {
            scheduleNextUtterance()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
    }
}
