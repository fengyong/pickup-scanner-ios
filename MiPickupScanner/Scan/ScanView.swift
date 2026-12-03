import SwiftUI

/// 扫描主界面：全屏相机 + 玻璃拟态控件。
struct ScanView: View {
    @EnvironmentObject var app: AppModel
    @State private var showSettings = false
    @State private var showCodeSheet = false

    var body: some View {
        ZStack {
            cameraLayer
            scrims
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                bottomPanel
            }
            if app.scan.listening {
                ListeningOverlay(text: app.scan.heardText)
                    .transition(.opacity)
            }
            if let alert = app.scan.alert {
                HitOverlay(alert: alert, image: app.scan.hitImage, paused: !app.scan.isScanning)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: app.scan.alert)
        .animation(.easeInOut(duration: 0.2), value: app.scan.listening)
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: app.settings)
        }
        .sheet(isPresented: $showCodeSheet) {
            CodeSheet()
                .presentationDetents([.height(340)])
        }
    }

    // MARK: - 相机

    @ViewBuilder
    private var cameraLayer: some View {
        if app.camera.isAvailable, app.camera.isRunning {
            CameraPreview(session: app.camera.session)
                .ignoresSafeArea()
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.07, green: 0.09, blue: 0.14), .black],
                    startPoint: .top, endPoint: .bottom
                )
                VStack(spacing: 12) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 52, weight: .light))
                        .foregroundStyle(.white.opacity(0.35))
                    Text(app.camera.errorMessage ?? "相机预览")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .ignoresSafeArea()
        }
    }

    private var scrims: some View {
        VStack {
            LinearGradient(
                colors: [.black.opacity(0.55), .clear],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 140)
            Spacer()
            LinearGradient(
                colors: [.clear, .black.opacity(0.72)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 320)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack(spacing: 10) {
            // 目标胶囊可点：第一次用最自然的动作就是「点那个未设置提示」，
            // 点它直接进取件码面板（之前是纯展示，一个交互死胡同）
            Button {
                HapticsService.tick()
                showCodeSheet = true
            } label: {
                TargetCapsule(code: app.settings.target, pendingCount: app.settings.pending.count)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("target-capsule")
            Spacer(minLength: 0)
            Menu {
                ForEach(SettingsStore.intervalOptions, id: \.self) { sec in
                    Button {
                        app.settings.intervalSec = sec
                        if app.scan.isScanning {
                            // 正在扫描时改间隔：立刻按新节拍重排
                            app.scan.stopScan()
                            app.scan.startScan()
                        }
                    } label: {
                        if app.settings.intervalSec == sec {
                            Label("\(sec) 秒", systemImage: "checkmark")
                        } else {
                            Text("\(sec) 秒")
                        }
                    }
                }
            } label: {
                GlassChip {
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                        Text("\(app.settings.intervalSec)s")
                            .monospacedDigit()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                }
            }
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings-button")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    // MARK: - 底部面板

    private var bottomPanel: some View {
        VStack(spacing: 14) {
            statusRow
            if !app.settings.pending.isEmpty {
                queueRow
            }
            if !app.scan.allCodes.isEmpty {
                codeChips
            }
            controlsRow
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    /// 待找队列：排在当前目标后面的码。点任意一个 = 插队先找它（旧目标回队头）。
    private var queueRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.to.line.compact")
                    Text("待找")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.5))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.white.opacity(0.08)))

                ForEach(Array(app.settings.pending.enumerated()), id: \.element) { index, code in
                    Button {
                        HapticsService.tick()
                        _ = app.scan.applyTarget(code)
                    } label: {
                        HStack(spacing: 5) {
                            if index == 0 {
                                Text("下一个")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Theme.accent)
                            }
                            Text(code)
                                .font(Theme.codeFont(15))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            Capsule().fill(Color.white.opacity(0.12))
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                index == 0 ? Theme.accent.opacity(0.6) : .white.opacity(0.16),
                                lineWidth: 1
                            )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private var statusRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(app.scan.isScanning ? Theme.accent : Color.white.opacity(0.35))
                    .frame(width: 7, height: 7)
                    .shadow(color: app.scan.isScanning ? Theme.accent.opacity(0.8) : .clear, radius: 4)
                Text(app.scan.statusText)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if app.scan.isScanning {
                    Text("\(app.scan.frameCount) 帧")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            if app.scan.isScanning {
                VoteProgress(
                    count: app.scan.voteCount,
                    threshold: app.scan.voteThreshold
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
        )
    }

    private var codeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(app.scan.allCodes, id: \.self) { code in
                    let isHit = code == app.scan.hitCode
                    // 形近候选（如 279O）和精确码在圆角字体里长得一样，必须靠颜色区分
                    let isShapeCand = Matcher.isShapeCandidate(code)
                    Button {
                        HapticsService.tick()
                        // 形近候选不是合法目标码（含字母），applyTarget 会拒绝——
                        // 和原版一致：必须看返回值，拒绝时不能假装切换成功
                        _ = app.scan.applyTarget(code)
                    } label: {
                        Text(code)
                            .font(Theme.codeFont(15))
                            .monospacedDigit()
                            .foregroundStyle(isHit ? Color.black : (isShapeCand ? Theme.warning : .white))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                Capsule().fill(isHit ? Theme.success : Color.white.opacity(0.12))
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isHit ? Theme.success
                                        : (isShapeCand ? Theme.warning.opacity(0.7) : .white.opacity(0.16)),
                                    lineWidth: 1
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 0) {
            GlassCircleButton(systemName: "keyboard.fill", size: 52, tint: .white.opacity(0.9)) {
                showCodeSheet = true
            }
            .accessibilityIdentifier("manual-input-button")
            Spacer()
            Button {
                HapticsService.tick()
                app.scan.toggleScan()
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            app.scan.isScanning
                                ? AnyShapeStyle(Color.white.opacity(0.16))
                                : AnyShapeStyle(Theme.accent.gradient)
                        )
                        .frame(width: 76, height: 76)
                    Circle()
                        .strokeBorder(.white.opacity(0.35), lineWidth: 3)
                        .frame(width: 64, height: 64)
                    Image(systemName: app.scan.isScanning ? "stop.fill" : "viewfinder")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("scan-toggle")
            Spacer()
            HoldToTalkButton(
                onStart: { app.scan.voicePressBegan() },
                onEnd: { app.scan.voicePressEnded() },
                onCancel: { app.scan.voicePressCancelled() },
                listening: app.scan.listening
            )
            .accessibilityIdentifier("mic-button")
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - 组件

/// 目标码胶囊：像个登机牌。后面还排着待找的码时带一个 +N 徽标。
struct TargetCapsule: View {
    let code: String
    var pendingCount: Int = 0

    var body: some View {
        GlassChip {
            HStack(spacing: 8) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(code.isEmpty ? Color.white.opacity(0.4) : Theme.accent)
                if code.isEmpty {
                    Text("未设置取件码")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.55))
                } else {
                    Text(code)
                        .font(Theme.codeFont(22))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .tracking(2)
                }
                if pendingCount > 0 {
                    Text("+\(pendingCount)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.accent.opacity(0.18)))
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: code)
        .animation(.easeInOut(duration: 0.15), value: pendingCount)
    }
}

/// 玻璃小胶囊容器
struct GlassChip<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
    }
}

/// 投票进度：让「为什么还没响」变得可见。分母跟当前门槛走，不写死。
struct VoteProgress: View {
    let count: Int
    let threshold: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<max(threshold, 1), id: \.self) { i in
                Capsule()
                    .fill(i < count ? Theme.accent : Color.white.opacity(0.18))
                    .frame(height: 4)
            }
            Text("\(count)/\(threshold)")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
        }
    }
}

/// 按住说话（上滑取消）
struct HoldToTalkButton: View {
    var onStart: () -> Void
    var onEnd: () -> Void
    var onCancel: () -> Void
    var listening: Bool

    @State private var pressing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(listening ? Theme.accent : Color.white.opacity(0.14))
                .frame(width: 64, height: 64)
                .overlay(
                    Circle().strokeBorder(
                        listening ? Theme.accent : .white.opacity(0.22),
                        lineWidth: listening ? 2 : 0.5
                    )
                )
            Image(systemName: listening ? "waveform" : "mic.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.variableColor.iterative, isActive: listening)
        }
        .scaleEffect(pressing ? 0.94 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: pressing)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !pressing {
                        pressing = true
                        onStart()
                    }
                }
                .onEnded { value in
                    pressing = false
                    if value.translation.height < -70 {
                        onCancel()
                    } else {
                        onEnd()
                    }
                }
        )
        .accessibilityLabel("按住说话")
    }
}

/// 录音中的浮层：实时转写。
struct ListeningOverlay: View {
    let text: String

    var body: some View {
        VStack {
            Spacer()
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .foregroundStyle(Theme.accent)
                        .symbolEffect(.variableColor.iterative)
                    Text("正在听…")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                }
                Text(text.isEmpty ? "「我要查询2790」" : text)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(text.isEmpty ? .white.opacity(0.4) : .white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("松开执行 · 上滑取消")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
            .background(
                // 深色实底 + 轻材质，任何背景下都可读
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.black.opacity(0.72))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(.ultraThinMaterial.opacity(0.35))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 150)
        }
        .background(Color.black.opacity(0.28).ignoresSafeArea())
        // 纯信息展示，不吃触摸——录音操作在话筒按钮的手势上，
        // 这层浮层永远不该挡住其他控件
        .allowsHitTesting(false)
    }
}

/// 命中横幅：大码 + 匹配等级 + 命中照片（画了码框）+ 存图确认。
struct HitOverlay: View {
    let alert: HitAlert
    var image: UIImage?
    /// 自动暂停后横幅会一直挂着（扫描停了），提示语换成暂停语义
    var paused: Bool

    private var isShape: Bool { alert.tier == "shape" }

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: isShape
                                    ? [Theme.warning, Theme.warning.opacity(0.75)]
                                    : [Theme.success, Color(red: 0.13, green: 0.65, blue: 0.42)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 76, height: 76)
                        .shadow(color: (isShape ? Theme.warning : Theme.success).opacity(0.28), radius: 10)
                    Image(systemName: isShape ? "magnifyingglass" : "checkmark")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                }
                VStack(spacing: 6) {
                    Text(isShape ? "形近匹配" : "找到了")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text(alert.code)
                        .font(.system(size: 58, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .tracking(6)
                    if let image {
                        // 命中照片已经画了码框：低头看一眼就知道码在哪张面单上
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 150)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
                            )
                            .padding(.top, 6)
                    }
                    if isShape {
                        Text("读出的是 \(alert.hitCode)，请确认标签")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Theme.warning)
                    } else if paused {
                        Text("已自动暂停 · 照片已存入相册")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.white.opacity(0.55))
                    } else {
                        Text("照片已存入相册")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
            .padding(.vertical, 28)
            .padding(.horizontal, 30)
            .background(
                // 深色实底 + 一层轻材质：保证浅色背景下（或浅色模式）卡片依旧可读，
                // 不会出现「白屏」一样的白块
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .fill(Color.black.opacity(0.72))
                    .overlay(
                        RoundedRectangle(cornerRadius: 32, style: .continuous)
                            .fill(.ultraThinMaterial.opacity(0.35))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                (isShape ? Theme.warning : Theme.success).opacity(0.7),
                                (isShape ? Theme.warning : Theme.success).opacity(0.15),
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.5
                    )
            )
            .shadow(color: .black.opacity(0.45), radius: 30, y: 12)
            .padding(.horizontal, 28)
            Spacer(minLength: 0)
        }
        // 让卡片偏上一点：给底部控制区让位，视线不用从包裹上移太远
        .padding(.bottom, 150)
        // 纯信息展示，不吃触摸——否则浮层在的时候整个界面按钮全瞎
        .allowsHitTesting(false)
    }
}

/// 取件码面板：手动输入兜底 + 待找队列管理。
/// 没目标时主按钮是「开始扫描」；已有目标时多一个「加入队列」（一次取多个件）。
struct CodeSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""

    private var isValid: Bool { code.count == 4 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if !app.settings.target.isEmpty || !app.settings.pending.isEmpty {
                    queueStatusArea
                }
                Text("输入 4 位取件码")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextField("0000", text: $code)
                    .font(Theme.codeFont(38))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.plain)
                    .frame(height: 64)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                    .onChange(of: code) { _, v in
                        code = String(v.filter { $0.isASCII && $0.isNumber }.prefix(4))
                    }
                HStack(spacing: 10) {
                    if !app.settings.target.isEmpty, isValid {
                        Button {
                            HapticsService.tick()
                            _ = app.settings.addToPending(code)
                            dismiss()
                        } label: {
                            Text("加入队列")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.bordered)
                        .tint(Theme.accent)
                    }
                    Button {
                        HapticsService.tick()
                        if app.scan.applyTarget(code) {
                            app.scan.startScan()
                        }
                        dismiss()
                    } label: {
                        Text("开始扫描")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(!isValid)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("取件码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !app.settings.target.isEmpty {
                        Button("清空", role: .destructive) {
                            app.scan.clearTarget()
                            dismiss()
                        }
                    }
                }
            }
        }
    }

    /// 当前目标 + 待找队列。队列里的码可以在这里删掉。
    private var queueStatusArea: some View {
        VStack(spacing: 8) {
            if !app.settings.target.isEmpty {
                HStack(spacing: 10) {
                    Text("当前")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(app.settings.target)
                        .font(Theme.codeFont(22))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .tracking(2)
                    Spacer()
                }
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if !app.settings.pending.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("待找")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(app.settings.pending, id: \.self) { p in
                            HStack(spacing: 6) {
                                Text(p)
                                    .font(Theme.codeFont(17))
                                    .monospacedDigit()
                                Button {
                                    HapticsService.tick()
                                    app.settings.removeFromPending(p)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.body)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color(.secondarySystemBackground), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
    }
}
