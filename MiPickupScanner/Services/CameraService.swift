import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 相机管线：AVCaptureSession + 视频帧输出。
///
/// 识别不需要每帧都跑——扫描主循环按间隔取「最新一帧」，
/// 所以这里只保留最新 CVPixelBuffer，相机帧率的写入开销只是一个指针交换。
final class CameraService: NSObject, ObservableObject {
    @Published var isRunning = false
    @Published var isAvailable = false
    @Published var errorMessage: String?

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let videoQueue = DispatchQueue(label: "camera.frames")
    /// 保护 latestBuffer / runningPublished / stoppingByUs 这几个跨线程状态
    private let stateLock = NSLock()
    private var latestBuffer: CVPixelBuffer?
    /// 相机每到一帧就 +1。grabFrame 用它判断「这一帧有没有被取过」——
    /// 没有新帧时必须返回 nil，否则相机停帧时扫描循环会把同一张图反复投给投票闸门。
    private var frameSeq: UInt64 = 0
    private var consumedSeq: UInt64 = 0
    /// 会话是否已配置过（输入输出都加好了）。只在 sessionQueue 上读写。
    private var configured = false
    /// 是我们自己调用 stop() 停的会话：这种停止是正常路径，不该报「相机停止」
    private var stoppingByUs = false
    /// 界面上「正在运行」的对外认知，由 publishRunning() 与 session.isRunning 同步
    private var runningPublished = false

    /// 相机被系统中断 / 出错时回调（切后台、来电、被其他应用抢占等）
    var onInterrupted: ((String) -> Void)?

    override init() {
        super.init()
        registerObservers()
        checkAvailability()
    }

    /// 注册会话与应用生命周期通知。
    ///
    /// 通知注册放在 init 而不是 configure() 里：恢复流程会重复调用 configure，
    /// 注册在里面会挂出多份同样的观察者。
    private func registerObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(sessionWasInterrupted(_:)),
                       name: AVCaptureSession.wasInterruptedNotification, object: session)
        nc.addObserver(self, selector: #selector(sessionRuntimeError(_:)),
                       name: AVCaptureSession.runtimeErrorNotification, object: session)
        nc.addObserver(self, selector: #selector(sessionDidStop(_:)),
                       name: AVCaptureSession.didStopRunningNotification, object: session)
        // 回到前台：这是「中断之后把相机救回来」最可靠的时机
        nc.addObserver(self, selector: #selector(appDidBecomeActive),
                       name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    private func checkAvailability() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            isAvailable = true
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.isAvailable = granted
                    if granted { self?.configure() }
                    else { self?.errorMessage = "相机权限被拒绝" }
                }
            }
        default:
            isAvailable = false
            errorMessage = "相机权限被拒绝，请到设置里开启"
        }
    }

    /// 重新读一次相机授权状态。
    ///
    /// 原来只在 init 读一次：用户去系统设置里把权限打开或拒绝之后，
    /// App 里的 isAvailable 永远停在旧值，只能杀进程重启。
    /// 主线程调用。
    private func refreshAuthorization() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            if !isAvailable {
                isAvailable = true
                errorMessage = nil
            }
        case .notDetermined:
            // 不主动弹权限框——等用户自己要用相机时再问
            break
        default:
            if isAvailable { isAvailable = false }
            errorMessage = "相机权限被拒绝，请到系统设置里开启"
        }
    }

    /// 把「正在运行」的状态同步给界面。
    ///
    /// isRunning 曾经是**单向的**：只有 configure() 里置过一次 true，
    /// 中断/停止通知把它置 false 之后再没人刷回来 —— 界面门控
    /// `isAvailable && isRunning` 于是永久失效（预览只剩「相机预览」占位黑屏，
    /// 扫描也被 stopScan 停掉），只能杀进程重开。
    ///
    /// 现在有两个复位入口：
    ///   1. captureOutput —— 帧到就说明相机真的在出图，状态自动刷回来；
    ///   2. start() —— 回到前台时显式把会话拉起来。
    private func publishRunning(_ running: Bool) {
        stateLock.lock()
        runningPublished = running
        stateLock.unlock()
        if Thread.isMainThread {
            if isRunning != running { isRunning = running }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.isRunning != running { self.isRunning = running }
            }
        }
    }

    private func configure() {
        sessionQueue.async { [weak self] in
            self?.configureOnSessionQueue()
        }
    }

    /// 必须在 sessionQueue 上执行。
    ///
    /// 已经配置过就只负责把会话拉起来——恢复流程会反复调它，
    /// 重复 addInput/addOutput 会直接抛异常。
    private func configureOnSessionQueue() {
        guard !configured else {
            if !session.isRunning { session.startRunning() }
            publishRunning(session.isRunning)
            return
        }

        session.beginConfiguration()
        session.sessionPreset = .photo

        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            session.commitConfiguration()
            DispatchQueue.main.async {
                // 相机打不开时必须把 isAvailable 一起置 false：
                // 否则 startScan() 的 isAvailable 门控放行，grabFrame() 永远
                // 拿不到帧，界面卡在「扫描中…」且帧数停在 0，全程没有任何报错。
                self.isAvailable = false
                self.errorMessage = "相机打不开"
                self.onInterrupted?("相机打不开")
            }
            return
        }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ]
        output.setSampleBufferDelegate(self, queue: videoQueue)
        if session.canAddOutput(output) {
            session.addOutput(output)
        }
        session.commitConfiguration()
        configured = true
        session.startRunning()
        publishRunning(session.isRunning)
    }

    /// 确保相机可用：刷新权限 → 必要时配置 → 拉起会话 → 同步 isRunning。
    ///
    /// **幂等**，可以反复调用。这是 isRunning 唯一的复位入口——
    /// 之前这个方法存在但全工程没人调用，而 isRunning 又只能在这里被置回 true，
    /// 于是任何一次中断之后相机就再也回不来了。
    func start() {
        if Thread.isMainThread {
            refreshAuthorization()
        } else {
            DispatchQueue.main.async { [weak self] in self?.refreshAuthorization() }
        }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.configured else {
                // 没配置过：只有权限已授予才配。否则只会报「相机打不开」，
                // 把真正的权限提示盖掉。
                guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
                self.configureOnSessionQueue()
                return
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            self.publishRunning(self.session.isRunning)
        }
    }

    /// 主动停会话（切后台用）。stopRunning 是阻塞调用，必须在 sessionQueue 上做。
    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            // 只有会话真的在跑才会收到 didStopRunning 通知；没在跑时置位，
            // 这面旗子就永远等不到复位，下一次**非预期**停止会被当成正常路径吞掉。
            let wasRunning = self.session.isRunning
            self.stateLock.lock()
            self.stoppingByUs = wasRunning
            self.stateLock.unlock()
            if wasRunning {
                self.session.stopRunning()
            }
            self.publishRunning(false)
        }
    }

    /// 取出最新一帧。**同一帧只会被取走一次**：相机停帧时返回 nil，
    /// 扫描循环就不会把同一张图连续投给投票闸门（确定性引擎下那等于闸门失效）。
    func grabFrame() -> CVPixelBuffer? {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let buffer = latestBuffer, frameSeq != consumedSeq else { return nil }
        consumedSeq = frameSeq
        return buffer
    }

    // MARK: - 中断

    @objc private func sessionWasInterrupted(_ note: Notification) {
        let reason = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
        let text = reason == AVCaptureSession.InterruptionReason.videoDeviceNotAvailableWithMultipleForegroundApps.rawValue
            ? "相机被系统中断了（分屏占用）"
            : "相机被系统中断了"
        DispatchQueue.main.async {
            // 中断是暂时的：iOS 会在中断结束后自动恢复会话，
            // 之后的帧到达会把 isRunning 刷回来（见 captureOutput）。
            self.publishRunning(false)
            self.onInterrupted?(text)
        }
    }

    @objc private func sessionRuntimeError(_ note: Notification) {
        DispatchQueue.main.async {
            self.publishRunning(false)
            self.onInterrupted?("相机出错了，请重开扫描")
        }
    }

    @objc private func sessionDidStop(_ note: Notification) {
        DispatchQueue.main.async {
            // 自己调用 stop() 停的会话是正常路径（切后台），不算异常
            self.stateLock.lock()
            let byUs = self.stoppingByUs
            self.stoppingByUs = false
            self.stateLock.unlock()
            if byUs { return }
            guard self.isRunning else { return }
            self.publishRunning(false)
            self.onInterrupted?("相机停止了，请重开扫描")
        }
    }

    /// 回到前台：刷新权限 + 把会话拉起来 + 把 isRunning 刷回 true。
    @objc private func appDidBecomeActive() {
        start()
    }
}

extension CameraService: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        stateLock.lock()
        latestBuffer = buffer
        frameSeq &+= 1
        let stale = !runningPublished
        stateLock.unlock()

        // 帧到 = 相机真的在出图。如果 isRunning 因为一次中断卡在 false，
        // 这里就是把它刷回 true 的时机（会话被系统中断后 iOS 会自动恢复）。
        if stale {
            publishRunning(session.isRunning)
        }
    }
}

// MARK: - 预览

/// SwiftUI 包装的相机预览层。
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.videoPreviewLayer.session = session
        v.videoPreviewLayer.videoGravity = .resizeAspectFill
        if let conn = v.videoPreviewLayer.connection, conn.isVideoRotationAngleSupported(90) {
            conn.videoRotationAngle = 90
        }
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}

// MARK: - CGImage 工具

enum ImageTool {
    /// 共享的 CIContext。
    ///
    /// 每帧新建一个 CIContext 会反复分配 Metal 资源：真机实测单这一步就要
    /// 40~76ms/帧，而且进程内存一路涨（footprint 峰值 ~178MB）。
    /// Apple 的建议是建一个然后长期复用。
    /// CIContext 本身是线程安全的，但本 App 只在扫描主循环这一条串行路径上用它。
    private static let sharedContext = CIContext()

    /// CVPixelBuffer → CGImage
    static func makeCGImage(from buffer: CVPixelBuffer) -> CGImage? {
        let ci = CIImage(cvPixelBuffer: buffer)
        return sharedContext.createCGImage(ci, from: ci.extent)
    }

    /// 识别前预处理：长边压到 1600（实测口径）+ 转灰度。
    ///
    /// 真机相机出的是 12MP 级全分辨率帧，不先降采样就切块放大会把
    /// 内存和耗时炸上天；而取件码识别只需要明暗对比，颜色信息无用，
    /// 灰度后内存降到 1/3、识别更快、云端上传也更小。
    /// 命中后存相册的那张图保留彩色（用户要靠颜色认包裹）。
    static func preprocessForOCR(_ image: CGImage) -> CGImage {
        grayscale(downscale(image, longEdge: 1600))
    }

    /// 去色：8bpp 灰度。灰度图后续的缩放/切块会保持灰度（见 makeLike）。
    static func grayscale(_ image: CGImage) -> CGImage {
        guard let graySpace = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)
                ?? Optional(CGColorSpaceCreateDeviceGray()),
              let grayCtx = CGContext(
                data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue
              )
        else { return image }
        grayCtx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return grayCtx.makeImage() ?? image
    }

    /// 按源图色彩模型建画布：灰度进灰度出，彩色进 RGBA 出。
    /// 全部走 RGB 会把灰度图悄悄膨胀回 3 倍，白做灰度化。
    private static func makeContext(width: Int, height: Int, like image: CGImage) -> CGContext? {
        let gray = image.colorSpace?.model == .monochrome
        if gray {
            return CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        }
        return CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    /// 长边缩放到 target（绝不放大），供云端引擎压图。
    static func downscale(_ image: CGImage, longEdge: Int) -> CGImage {
        let long = max(image.width, image.height)
        guard long > longEdge else { return image }
        let scale = CGFloat(longEdge) / CGFloat(long)
        let w = max(1, Int(CGFloat(image.width) * scale))
        let h = max(1, Int(CGFloat(image.height) * scale))
        guard let ctx = makeContext(width: w, height: h, like: image) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    /// 切块的元数据：除了图本身，还有它在**原图**（左上原点像素坐标）里的裁剪位置和尺寸。
    /// 供包围盒换算：块内坐标 → 原图坐标。
    struct TileInfo {
        let image: CGImage
        let x: Int
        let y: Int
        let width: Int
        let height: Int
    }

    static func tilesWithMeta(_ image: CGImage, rows: Int, cols: Int, scale: CGFloat) -> [TileInfo] {
        let w = image.width, h = image.height
        let tileW = w / cols, tileH = h / rows
        var out: [TileInfo] = []
        for r in 0..<rows {
            for c in 0..<cols {
                let ovW = tileW / 8, ovH = tileH / 8
                let x = max(0, c * tileW - ovW), y = max(0, r * tileH - ovH)
                let tw = min(tileW + ovW * 2, w - x), th = min(tileH + ovH * 2, h - y)
                guard let crop = image.cropping(to: CGRect(x: x, y: y, width: tw, height: th)) else { continue }
                if let scaled = scaleImage(crop, scale: scale) {
                    out.append(TileInfo(image: scaled, x: x, y: y, width: tw, height: th))
                } else {
                    out.append(TileInfo(image: crop, x: x, y: y, width: tw, height: th))
                }
            }
        }
        return out
    }

    static func scaleImage(_ image: CGImage, scale: CGFloat) -> CGImage? {
        let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
        guard w > 0, h > 0, let ctx = makeContext(width: w, height: h, like: image) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// JPEG 编码（云端引擎上传用），长边 1600、质量 0.7，和原版压缩口径一致。
    /// 灰度图编码出来自动是灰度 JPEG，体积更小。
    static func jpegData(_ image: CGImage, longEdge: Int = 1600, quality: CGFloat = 0.7) -> Data? {
        let small = downscale(image, longEdge: longEdge)
        let data = NSMutableData()
        guard
            let dest = CGImageDestinationCreateWithData(
                data, UTType.jpeg.identifier as CFString, 1, nil
            )
        else { return nil }
        CGImageDestinationAddImage(dest, small, [
            kCGImageDestinationLossyCompressionQuality: quality,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
