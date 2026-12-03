import Foundation
import UIKit
import Photos

/// 命中横幅状态
struct HitAlert: Equatable {
    var code: String        // 目标码
    var tier: String        // exact / shape
    var hitCode: String     // 本帧命中的候选码原文（形近时是 279O）
    var timestamp: Date
}

/// 扫描主循环编排。移植自小程序 pages/scan/index.js 的全部防误报语义：
/// 飞行帧保护（loopToken + frameTarget 快照）、失败退避、15 秒提醒冷却、
/// 换码/清空/重扫的状态清零补丁、命中三通道反馈。
@MainActor
final class ScanViewModel: ObservableObject {

    // MARK: - 界面状态

    @Published var isScanning = false
    @Published var listening = false
    @Published var heardText = ""
    @Published var statusText = "按住话筒，说「我要查询2790」"
    @Published var frameCount = 0
    @Published var voteCount = 0
    @Published var voteRatio: Double = 0
    @Published var voteThreshold: Int = VoteConfig.threshold
    /// 本帧命中的候选码原文。形近命中时是 '279O' 而不是目标码 '2790'，
    /// 界面靠它高亮对应的 chip。
    @Published var hitCode = ""
    @Published var alert: HitAlert?
    /// 命中照片（画了码框的那张），跟着横幅一起展示。清横幅时一起清。
    @Published var hitImage: UIImage?
    /// 当前目标是否已经命中过（自动暂停后的状态）。
    /// 换目标时不把已找到的码塞回队列，全靠它把关。
    private(set) var activeTargetFound = false
    /// 本次扫描累计看到的码（新的在前）
    @Published var allCodes: [String] = []
    @Published var lastError: String?

    // MARK: - 依赖

    let settings: SettingsStore
    let history: HistoryStore
    let camera: CameraService
    let speech: SpeechService

    // MARK: - 内部状态

    private var vote = VoteCounter()
    private var loopToken = 0
    /// 命中横幅的「代」：每次清横幅 +1。persistShot 的异步定位回来时靠它判断
    /// 这张照片还该不该挂到横幅上。
    private var hitGeneration = 0
    private var busy = false
    private var lastHitAt: Date?
    private var failStreak = 0
    private var scanTask: Task<Void, Never>?
    /// 是否已切到后台。切后台必然触发相机中断，别用「相机被中断」盖掉
    /// 「已暂停（切到后台自动停）」这种更有用的提示。
    private var isBackgrounded = false
    /// 识别引擎缓存：设置没变就复用同一个引擎，不每帧新建
    private let engineCache = RecognitionEngineCache()

    /// 本次扫描累计看到的码最多留多少个（防 chips 渲染膨胀）
    static let allCodesMax = 60
    /// 连续识别失败时的重试间隔上限（毫秒）
    static let failBackoffMaxMs = 30_000
    /// 两次提醒之间的最小间隔
    static let hitCooldown: TimeInterval = 15

    init(settings: SettingsStore, history: HistoryStore, camera: CameraService, speech: SpeechService) {
        self.settings = settings
        self.history = history
        self.camera = camera
        self.speech = speech
        camera.onInterrupted = { [weak self] message in
            Task { @MainActor in
                guard let self else { return }
                // 先停扫描再设文案：stopScan() 会写「已停止」，
                // 顺序反了会把「相机被中断」这个关键提示盖掉。
                self.stopScan()
                // 切后台时的中断是必然事件，别用它盖掉更有用的「已暂停」提示
                if !self.isBackgrounded {
                    self.statusText = message
                }
            }
        }
    }

    // MARK: - 目标码

    /// 设置目标码。换目标 = 换了一个包裹，横幅/投票/累计状态必须一起归零。
    /// 被顶下来的旧目标如果还没找到，塞回待找队列队头——码不丢；
    /// 已经找到过的（自动暂停后换目标）不回队列。
    @discardableResult
    func applyTarget(_ code: String) -> Bool {
        let old = settings.target
        guard settings.applyTarget(code) else { return false }
        if !old.isEmpty, old != settings.target, !activeTargetFound {
            settings.prependToPending(old)
        }
        activeTargetFound = false
        vote.reset()
        clearHitState()
        if isScanning {
            frameCount = 0
            allCodes = []
            statusText = "扫描中…"
            failStreak = 0
        }
        // 冷却也要归零：上一轮的冷却不该压住新目标的真命中
        lastHitAt = nil
        return true
    }

    func clearTarget() {
        settings.clearTarget()
        stopScan()
        activeTargetFound = false
        clearHitState()
        allCodes = []
        vote.reset()
        statusText = "已清空，请说新的取件码"
    }

    /// 命中相关界面状态的清零补丁。
    /// 换目标码 / 重新开始扫描 / 清空目标，三处都必须一起清。
    private func clearHitState() {
        hitGeneration += 1
        alert = nil
        hitCode = ""
        hitImage = nil
        voteCount = 0
        voteRatio = 0
        voteThreshold = VoteConfig.threshold
    }

    // MARK: - 扫描循环

    func toggleScan() {
        if isScanning {
            stopScan()
        } else {
            startScan()
        }
    }

    func startScan() {
        let target = settings.target
        guard target.filter({ $0.isASCII && $0.isNumber }).count == 4 else {
            statusText = "先说或输入 4 位取件码"
            return
        }
        // 开扫描前先确保相机在跑：上一次中断之后会话可能还停着
        camera.start()
        guard camera.isAvailable else {
            statusText = camera.errorMessage ?? "相机不可用，请检查相机权限"
            return
        }
        guard !isScanning else { return }

        isScanning = true
        frameCount = 0
        allCodes = []
        statusText = "扫描中…"
        clearHitState()
        activeTargetFound = false
        vote.reset()
        // 冷却归零：重新开始扫描是一次新的用户意图
        lastHitAt = nil
        failStreak = 0
        loopToken += 1
        let token = loopToken
        scanTask = Task { [weak self] in
            await self?.runLoop(token: token)
        }
    }

    func stopScan() {
        guard isScanning else { return }
        loopToken += 1
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        statusText = "已停止"
    }

    private func runLoop(token: Int) async {
        while !Task.isCancelled, isScanning, token == loopToken {
            let t0 = Date()
            await scanOnce(token: token)
            if !isScanning || token != loopToken { break }
            let elapsed = Date().timeIntervalSince(t0) * 1000
            let wait = max(800, Double(settings.intervalSec) * 1000 - elapsed)
            let delay = failBackoff(wait)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000))
        }
    }

    /// 连续失败就把重试间隔翻倍，封顶；成功一帧即归零。
    private func failBackoff(_ waitMs: Double) -> Double {
        guard failStreak >= 2 else { return waitMs }
        return min(Double(Self.failBackoffMaxMs), waitMs * pow(2, Double(failStreak - 1)))
    }

    // MARK: - 识别引擎

    /// 引擎按设置指纹缓存：设置没变就复用同一个引擎。
    ///
    /// 以前每帧都 RecognitionEngineFactory.make 一次——本机引擎无所谓，
    /// 云端引擎却是每帧重建一份配置对象。
    private func currentEngine() -> RecognitionEngine {
        engineCache.engine(for: settings)
    }

    private func scanOnce(token: Int) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }

        // 记住这一帧属于哪一轮、照着哪个目标拍的。
        // 「停止 → 立刻重新开始」或扫描途中换码时，飞行中的旧帧不算进新轮次。
        let frameTarget = settings.target

        do {
            guard let buffer = camera.grabFrame() else {
                if camera.isAvailable == false {
                    statusText = camera.errorMessage ?? "相机不可用"
                }
                return
            }
            guard let raw = ImageTool.makeCGImage(from: buffer) else { return }
            // 彩色帧只留给命中存相册（用户靠颜色认包裹）；
            // 识别走灰度预处理：长边 1600 + 去色——取件码只需要明暗对比，
            // 灰度后内存 1/3、切块更快、云端上传更小。
            // 两者尺寸一致（同一个 downscale），识别出的包围盒直接映射回彩色图。
            let cgImage = ImageTool.downscale(raw, longEdge: 1600)
            let ocrImage = ImageTool.grayscale(cgImage)
            let candidates = try await currentEngine().recognizeCodes(in: ocrImage)
            guard token == loopToken, frameTarget == settings.target else { return }
            failStreak = 0
            applyFrame(candidates: candidates, image: cgImage)
        } catch {
            failStreak += 1
            // 停止 / 换轮 / 换码之后回来的失败帧不该改新一轮的界面
            if isScanning, token == loopToken, frameTarget == settings.target {
                let msg = error.localizedDescription
                statusText = "识别出错：" + CloudRecognitionEngine.redact(msg)
                lastError = msg
            }
        }
    }

    // MARK: - 单帧结果

    private func applyFrame(candidates: [CodeCandidate], image: CGImage) {
        // 用户点了停止，可能还有一帧正在飞。这帧回来时不该再改任何界面状态：
        // 否则「已停止」会被盖成「看到 N 个码」，还会弹出一个不震动不播报的命中横幅。
        guard isScanning else { return }

        let codes = candidates.map(\.code)
        let found = Matcher.findInFrame(settings.target, codes: codes)
        let voteState = vote.pushWithTransition(found)
        let triggered = voteState.triggered
        let justCrossed = voteState.justCrossed

        // 本轮看到的 + 之前累计看到的（新的在前）
        var merged: [String] = []
        var seen = Set<String>()
        for c in codes + allCodes where !seen.contains(c) {
            seen.insert(c)
            merged.append(c)
        }
        if merged.count > Self.allCodesMax {
            merged = Array(merged.prefix(Self.allCodesMax))
        }

        // hitCode 跟随横幅：
        //   - 本帧命中           → 高亮本帧的候选码
        //   - 本帧没命中、横幅在 → 沿用横幅那次的候选码
        //   - 横幅也没了         → 高亮一起清掉
        let prevAlert = alert
        var newHitCode = ""
        if found.hit {
            newHitCode = found.code ?? ""
        } else if triggered, let prev = prevAlert, !prev.hitCode.isEmpty {
            newHitCode = prev.hitCode
        }

        allCodes = merged
        frameCount += 1
        voteCount = vote.count()
        voteRatio = vote.ratio()
        voteThreshold = vote.effectiveThreshold()
        hitCode = newHitCode
        statusText = codes.isEmpty
            ? "没看到码，把手机怼近一点再拍"
            : "看到 \(codes.count) 个码"

        // 横幅：只要还在窗口内命中就一直挂着，移开了再收
        if triggered {
            if prevAlert == nil {
                alert = HitAlert(
                    code: settings.target,
                    tier: found.tier.rawValue,
                    hitCode: newHitCode,
                    timestamp: Date()
                )
            } else if let prev = prevAlert, newHitCode != prev.hitCode {
                alert = HitAlert(
                    code: prev.code,
                    tier: prev.tier,
                    hitCode: newHitCode,
                    timestamp: prev.timestamp
                )
            }
        } else if prevAlert != nil {
            alert = nil
        }

        // 提醒：刚越过阈值，且距离上次提醒超过冷却时间
        let cooled = lastHitAt.map { Date().timeIntervalSince($0) > Self.hitCooldown } ?? true
        if justCrossed, cooled, isScanning {
            lastHitAt = Date()
            // 命中码的包围盒：画在存档照片上，拿件时一眼定位
            let hitBox = candidates.first { $0.code == found.code }?.box
            onHit(found: found, image: image, box: hitBox)
        }
    }

    // MARK: - 命中

    /// 命中三通道反馈 + **自动暂停** + 队列推进。
    ///
    /// 自动暂停的语义（用户拍板）：响铃 = 这一件可以拿了，扫描别再空转；
    /// 用户拿到包裹后点取景键继续——队列里还有码就自动接着找下一个。
    private func onHit(found: FrameMatch, image: CGImage, box: CGRect?) {
        let code = settings.target
        alert = HitAlert(
            code: code,
            tier: found.tier.rawValue,
            hitCode: found.code ?? "",
            timestamp: Date()
        )

        HapticsService.hit()

        let next = settings.pending.first
        if settings.voiceEnabled {
            var msg = "找到了，取件码 " + spokenDigits(code)
            if let next {
                msg += "。下一个，" + spokenDigits(next)
            } else {
                msg += "。都找完了"
            }
            speech.speak(msg)
        }

        // 先停扫描再推进队列：stopScan 会写「已停止」，下面立刻盖成更有用的提示。
        // 队列推进走 settings 层（不动横幅/投票状态），命中横幅和照片保持挂着。
        stopScan()
        lastHitAt = nil
        if let next = settings.popPending(), settings.applyTarget(next) {
            statusText = "已自动暂停，拿到 \(code) 后点取景键接着找 \(next)"
        } else {
            activeTargetFound = true
            statusText = "已自动暂停，都找完了"
        }

        persistShot(image: image, code: code, tier: found.tier.rawValue, box: box)
    }

    /// 命中照片存档 + 相册。没有坐标时（云端引擎）全帧 OCR 兜底定位一次，
    /// 定位到了就画框；定位不到就存原图，不能因为画框失败丢掉存档。
    private func persistShot(image: CGImage, code: String, tier: String, box: CGRect?) {
        // 定位要 await 一轮全帧 OCR，期间用户可能已经继续找下一件（横幅被清）。
        // 记下这一代，回来的照片只在这一代还没变时才挂到横幅上，
        // 否则上一件的照片会挂到下一件的横幅里。
        let generation = hitGeneration
        Task {
            var finalBox = box
            if finalBox == nil {
                finalBox = await VisionRecognitionEngine.locateCode(code, in: image)
            }
            let annotated = HitPhotoAnnotator.annotate(image: image, box: finalBox, code: code)
            if generation == hitGeneration {
                hitImage = annotated
            }
            _ = history.push(code: code, tier: tier, image: annotated)
            await saveToAlbum(image: annotated)
        }
    }

    /// 逐位读法播报："2790" → "2 7 9 0"
    private func spokenDigits(_ code: String) -> String {
        code.map { String($0) }.joined(separator: " ")
    }

    /// 命中照片存相册。权限被拒时不能静默失败。
    private func saveToAlbum(image: UIImage) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            // 把原因说清楚，而不是静默失败
            statusText = "命中照片没存进相册（没有相册权限），已存进 App 记录"
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
        } catch {
            statusText = "存相册失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 语音

    /// 手指当前是否按在话筒上。
    /// 权限弹窗是异步的：用户可能在等待期间就松手了——这时绝不能开录音，
    /// 否则录音浮层永远挂着没人停（原版有这道守卫，移植时不能丢）。
    private var voicePressActive = false

    /// 按住说话开始
    func voicePressBegan() {
        voicePressActive = true
        guard !listening else { return }
        Task {
            let ok = await SpeechService.requestPermissions()
            guard ok else {
                statusText = "需要麦克风和语音识别权限"
                return
            }
            // 松手后才拿到权限：不开麦
            guard voicePressActive, !listening else { return }
            listening = true
            heardText = ""
            speech.startRecording(
                onPartial: { [weak self] text in
                    self?.heardText = text
                },
                onFinal: { [weak self] text, err in
                    self?.onVoiceFinal(text: text, error: err)
                }
            )
        }
    }

    /// 松手：结束并执行
    func voicePressEnded() {
        voicePressActive = false
        guard listening else { return }
        speech.stopRecording { [weak self] text, err in
            self?.onVoiceFinal(text: text, error: err)
        }
        listening = false
    }

    /// 划走取消：不执行指令
    func voicePressCancelled() {
        voicePressActive = false
        listening = false
        heardText = ""
        speech.cancel()
    }

    func onVoiceFinal(text: String, error: String?) {
        listening = false
        heardText = text

        if let error, !error.isEmpty {
            statusText = "识别失败：" + error
            return
        }
        if text.isEmpty {
            statusText = "没听清，再说一次"
            speak("没听清，请再说一次")
            return
        }

        // 已经有目标码时，光报一个 4 位数字不足以改目标码：
        // 「您有一个包裹待取，编号 2790」这种无关的话会把刚设好的码覆盖掉。
        let cmd = SpeechParser.parseCommand(text, hasTarget: !settings.target.isEmpty)

        switch cmd.action {
        case .stop:
            stopScan()
            speak("已停止扫描")
        case .reset:
            clearTarget()
            speak("已清空，请说新的取件码")
        case .query:
            if !cmd.code.isEmpty {
                // 多件口令「我要查询2790和6742」：第一个当目标，其余排进待找队列
                var queued: [String] = []
                if cmd.codes.count > 1 {
                    for c in cmd.codes.dropFirst() where settings.addToPending(c) {
                        queued.append(c)
                    }
                }
                if applyTarget(cmd.code) {
                    if queued.isEmpty {
                        speak("好的，正在找 " + spokenDigits(cmd.code))
                    } else {
                        speak("好的，先找 " + spokenDigits(cmd.code)
                              + "，再找 " + queued.map(spokenDigits).joined(separator: "，"))
                    }
                    startScan()
                } else {
                    speak("取件码应该是四位数字")
                }
            } else {
                statusText = "没听懂取件码，试试说「我要查询2790」"
                speak("没听清取件码")
            }
        case .add:
            if cmd.code.isEmpty {
                statusText = "没听懂取件码，试试说「加一个6742」"
                speak("没听清取件码")
            } else if settings.target.isEmpty {
                // 还没有目标码时，「加一个6742」就是直接设目标开始找
                if applyTarget(cmd.code) {
                    speak("好的，正在找 " + spokenDigits(cmd.code))
                    startScan()
                } else {
                    speak("取件码应该是四位数字")
                }
            } else if settings.addToPending(cmd.code) {
                speak("好的，找完 " + spokenDigits(settings.target)
                      + " 再找 " + spokenDigits(cmd.code))
                statusText = "已排队 \(cmd.code)，找完 \(settings.target) 自动接着找"
            } else {
                speak("这个码已经在找了")
                statusText = "\(cmd.code) 已经在目标或队列里"
            }
        case .unknown:
            statusText = "没听懂取件码，试试说「我要查询2790」"
            speak("没听清取件码")
        }
    }

    private func speak(_ text: String) {
        guard settings.voiceEnabled else { return }
        speech.speak(text)
    }

    // MARK: - 场景

    /// 切后台就停扫描，回来时把相机拉起来。
    ///
    /// 之前「回来」这一半是空的：相机一旦被系统中断（切后台、来电、锁屏）
    /// 就再也回不来——isRunning 卡在 false，界面永远停在「相机预览」占位黑屏，
    /// 扫描也被 stopScan 停掉，只能杀进程重开。
    /// 现在回到前台会调 camera.start()，把会话拉起来并把 isRunning 刷回 true。
    func scenePhaseChanged(isActive: Bool) {
        isBackgrounded = !isActive
        if isActive {
            camera.start()
        } else {
            if isScanning {
                stopScan()
                statusText = "已暂停（切到后台自动停）"
            }
            voicePressCancelled()
            speech.stopSpeaking()
            camera.stop()
        }
    }

    /// UI 测试演示态（仅 -ui-test-demo 启动参数触发）。
    func seedDemoState() {
        allCodes = ["2790", "7252", "279O", "6742", "6963", "8053"]
        hitCode = "2790"
        frameCount = 12
        voteCount = 3
        voteThreshold = 3
        voteRatio = 1
        statusText = "看到 6 个码"
        alert = HitAlert(code: "2790", tier: "exact", hitCode: "2790", timestamp: Date())
    }
}
