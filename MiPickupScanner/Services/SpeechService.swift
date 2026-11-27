import AVFoundation
import Speech

/// 语音层：按住说话（SFSpeechRecognizer）+ 播报（AVSpeechSynthesizer）。
///
/// 和原版 WechatSI 插件不同，iOS 的识别会话是独立对象、不是单例，
/// 所以不需要排队等上一轮回调——但仍保留「作废过期结果」的守卫：
/// cancel() 之后迟到的识别结果必须丢弃，不能被当成指令执行。
@MainActor
final class SpeechService: NSObject, ObservableObject {
    @Published var isListening = false
    @Published var heardText = ""

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh_CN"))
    private var audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var sessionToken = 0
    private let synthesizer = AVSpeechSynthesizer()

    var isAvailable: Bool {
        recognizer?.isAvailable ?? false
    }

    /// 申请语音识别 + 麦克风权限
    static func requestPermissions() async -> Bool {
        let speechOK = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
        let micOK = await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
        return speechOK && micOK
    }

    /// 开始一轮录音识别。onPartial 会多次回调，onFinal 只在结束/出错时回调一次。
    func startRecording(onPartial: @escaping (String) -> Void, onFinal: @escaping (String, String?) -> Void) {
        guard !isListening else { return }
        sessionToken += 1
        let token = sessionToken

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            onFinal("", "音频会话启动失败")
            return
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer?.supportsOnDeviceRecognition == true {
            req.requiresOnDeviceRecognition = false
        }
        request = req

        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.request?.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            input.removeTap(onBus: 0)
            onFinal("", "麦克风启动失败")
            return
        }

        isListening = true
        heardText = ""

        task = recognizer?.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in
                guard let self, token == self.sessionToken else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    self.heardText = text
                    onPartial(text)
                    if result.isFinal {
                        self.finishSession()
                        onFinal(text, nil)
                    }
                }
                if let error {
                    self.finishSession()
                    onFinal("", error.localizedDescription)
                }
            }
        }
    }

    /// 用户松手：结束本轮，把最终结果交出去。
    func stopRecording(onFinal: @escaping (String, String?) -> Void) {
        guard isListening else {
            onFinal("", nil)
            return
        }
        let partial = heardText
        request?.endAudio()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        // 等 isFinal 回调送达最终文本；给一个短兜底，防止结果永远不来
        let token = sessionToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, token == self.sessionToken, self.isListening else { return }
            self.finishSession()
            onFinal(self.heardText.isEmpty ? partial : self.heardText, nil)
        }
    }

    /// 取消：作废本轮，迟到的结果一律丢弃（划走不执行指令）。
    func cancel() {
        sessionToken += 1
        if isListening {
            request?.endAudio()
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        finishSession()
    }

    private func finishSession() {
        task?.cancel()
        task = nil
        request = nil
        isListening = false
    }

    // MARK: - 播报

    func speak(_ text: String, completion: (() -> Void)? = nil) {
        guard !text.isEmpty else {
            completion?()
            return
        }
        synthesizer.stopSpeaking(at: .immediate)
        let utter = AVSpeechUtterance(string: text)
        utter.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utter.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        if !synthesizer.isSpeaking {
            try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, options: [.duckOthers, .defaultToSpeaker])
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        synthesizer.speak(utter)
        // AVSpeechSynthesizer 没有逐句完成回调的可靠保证，播报是尽力而为的旁路，
        // completion 主要给「播报完再做别的」的调用方一个出口。
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { completion?() }
    }

    func stopSpeaking() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
