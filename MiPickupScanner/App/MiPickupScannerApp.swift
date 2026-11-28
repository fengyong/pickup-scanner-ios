import SwiftUI
import Combine

/// App 装配层：集中持有各服务与扫描编排对象。
@MainActor
final class AppModel: ObservableObject {
    let settings: SettingsStore
    let history: HistoryStore
    let camera: CameraService
    let speech: SpeechService
    let scan: ScanViewModel
    /// 转发子对象的状态变化用
    private var cancellables = Set<AnyCancellable>()

    init() {
        let settings = SettingsStore()
        let history = HistoryStore()
        let camera = CameraService()
        let speech = SpeechService()
        self.settings = settings
        self.history = history
        self.camera = camera
        self.speech = speech
        self.scan = ScanViewModel(
            settings: settings,
            history: history,
            camera: camera,
            speech: speech
        )
        forwardChildChanges()
        // UI 测试演示态：注入一组命中数据，让截图能覆盖命中横幅/记录列表。
        // 只在带 -ui-test-demo 启动参数时生效。
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-ui-test-demo") {
            history.clearAll()
            settings.applyTarget("2790")
            _ = history.push(code: "2790", tier: "exact", image: Self.demoImage())
            _ = history.push(code: "6742", tier: "shape", image: Self.demoImage())
            scan.seedDemoState()
        }
        // 干净态截图用：清掉可能残留的目标码与记录
        if args.contains("-ui-test-clean") {
            settings.clearTarget()
            history.clearAll()
        }
    }

    /// 当前选中的 Tab（0=扫描 1=记录）。历史记录「找这个」后自动跳回扫描页。
    @Published var selectedTab = 0

    /// 把子对象的状态变化转发给 AppModel。
    ///
    /// SwiftUI 只订阅被声明为 @EnvironmentObject / @ObservedObject / @StateObject
    /// 的对象。app.camera / app.scan / app.history / app.settings 都只是
    /// AppModel 上的**普通属性**，它们各自是 ObservableObject —— 它们的
    /// @Published 变化**不会**让读取它们的视图重绘。
    ///
    /// 真机实测的后果：相机 isRunning 从 false 变 true 时扫描页不重绘，
    /// 取景层永远停在「相机预览」占位黑屏；帧数、状态文字也一直不动。
    /// 这里把子对象的 objectWillChange 转发上来，重绘就正常了。
    private func forwardChildChanges() {
        camera.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        scan.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        settings.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        history.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    private static func demoImage() -> UIImage {
        let size = CGSize(width: 200, height: 200)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let colors = [UIColor.systemBlue.cgColor, UIColor.systemPurple.cgColor]
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors as CFArray, locations: [0, 1]
            )!
            ctx.cgContext.drawLinearGradient(
                gradient,
                start: .zero, end: CGPoint(x: size.width, y: size.height), options: []
            )
        }
    }
}

@main
struct MiPickupScannerApp: App {
    @StateObject private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in
            app.scan.scenePhaseChanged(isActive: phase == .active)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        TabView(selection: $app.selectedTab) {
            ScanView()
                .tabItem {
                    Label("扫描", systemImage: "viewfinder")
                }
                .tag(0)
            HistoryView()
                .tabItem {
                    Label("记录", systemImage: "clock.arrow.circlepath")
                }
                .tag(1)
        }
        .tint(Theme.accent)
    }
}
