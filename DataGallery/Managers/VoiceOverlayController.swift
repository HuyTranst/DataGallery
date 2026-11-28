import Foundation
import AVFoundation

/// Điều khiển phát giọng nói AI (file từ `data/voices`) hoặc đọc văn bản ngẫu nhiên theo thời lượng video, trộn âm song song với nhạc nền
final class VoiceOverlayController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published var isSpeaking: Bool = false

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var scheduleTimer: Timer?
    private var isActiveSession: Bool = false

    private var voiceFileURLs: [URL] = []
    private var fallbackText: String = ""
    private var videoDuration: Double = 10.0
    private var currentVolume: Float = 1.0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Cập nhật âm lượng phát giọng nói AI (0.0 ... 1.0)
    func setVolume(_ volume: Float) {
        let clamped = max(0.0, min(1.0, volume))
        currentVolume = clamped
        audioPlayer?.volume = clamped
    }

    /// Kích hoạt phát giọng nói ngẫu nhiên trong lúc video đang chạy
    /// - Parameters:
    ///   - voiceFiles: Danh sách file giọng nói AI đã chọn (rỗng nếu dùng đọc văn bản trực tiếp)
    ///   - fallbackText: Văn bản đọc trực tiếp nếu không dùng file giọng AI
    ///   - videoDuration: Thời lượng video để phân bổ ngẫu nhiên
    func startRandomSchedule(voiceFiles: [URL], fallbackText: String, videoDuration: Double) {
        let cleanedText = fallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !voiceFiles.isEmpty || !cleanedText.isEmpty else {
            stop()
            return
        }

        configureAudioSessionForMixing()
        self.voiceFileURLs = voiceFiles
        self.fallbackText = cleanedText
        self.videoDuration = max(videoDuration, 3.0)
        self.isActiveSession = true

        scheduleNextUtterance(initialDelay: Double.random(in: 0.4...min(2.2, max(0.7, self.videoDuration * 0.25))))
    }

    /// Dừng ngay lập tức việc phát giọng nói (cả AI file và TTS) và hủy lịch hẹn
    func stop() {
        isActiveSession = false
        scheduleTimer?.invalidate()
        scheduleTimer = nil

        audioPlayer?.stop()
        audioPlayer = nil

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
    }

    /// Nghe thử một file giọng nói AI
    func previewAudioFile(at url: URL) {
        stop()
        configureAudioSessionForMixing()
        playAudioFile(url)
    }

    /// Nghe thử đọc văn bản trực tiếp
    func previewSpeak(text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        stop()
        configureAudioSessionForMixing()
        speakUtterance(text: pickRandomSegment(from: cleaned))
    }

    private func scheduleNextUtterance(initialDelay: Double? = nil) {
        scheduleTimer?.invalidate()
        guard isActiveSession else { return }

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

            let currentlyPlaying = (self.audioPlayer?.isPlaying == true) || self.synthesizer.isSpeaking
            if currentlyPlaying {
                self.scheduleNextUtterance(initialDelay: 1.5)
                return
            }

            if let fileURL = self.voiceFileURLs.randomElement() {
                self.playAudioFile(fileURL)
            } else if !self.fallbackText.isEmpty {
                let segment = self.pickRandomSegment(from: self.fallbackText)
                self.speakUtterance(text: segment)
            }
        }
    }

    private func playAudioFile(_ url: URL) {
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.volume = currentVolume
            player.prepareToPlay()
            self.audioPlayer = player
            DispatchQueue.main.async {
                self.isSpeaking = true
            }
            player.play()
        } catch {
            DispatchQueue.main.async {
                self.isSpeaking = false
            }
            if isActiveSession {
                scheduleNextUtterance(initialDelay: 2.0)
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
        utterance.rate = 0.45
        utterance.pitchMultiplier = 1.08
        utterance.volume = currentVolume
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

    // MARK: - AVAudioPlayerDelegate

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
        if isActiveSession {
            scheduleNextUtterance()
        }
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
