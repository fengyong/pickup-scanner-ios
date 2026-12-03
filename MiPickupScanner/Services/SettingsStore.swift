import Foundation
import Combine

/// 用户设置 + 目标码持久化（UserDefaults）。
@MainActor
final class SettingsStore: ObservableObject {
    enum EngineMode: String, CaseIterable, Identifiable {
        case onDevice
        case cloud
        var id: String { rawValue }
        var label: String {
            switch self {
            case .onDevice: return "本机识别"
            case .cloud: return "云端识别"
            }
        }
        var caption: String {
            switch self {
            case .onDevice: return "Apple Vision，免费离线"
            case .cloud: return "MiniMax / OpenAI 兼容视觉模型"
            }
        }
    }

    @Published var engineMode: EngineMode {
        didSet { defaults.set(engineMode.rawValue, forKey: "engineMode") }
    }
    @Published var cloudBaseURL: String {
        didSet { defaults.set(cloudBaseURL, forKey: "cloudBaseURL") }
    }
    @Published var cloudAPIKey: String {
        didSet { defaults.set(cloudAPIKey, forKey: "cloudAPIKey") }
    }
    @Published var cloudModel: String {
        didSet { defaults.set(cloudModel, forKey: "cloudModel") }
    }
    @Published var cloudImageFirst: Bool {
        didSet { defaults.set(cloudImageFirst, forKey: "cloudImageFirst") }
    }
    /// 扫描间隔（秒）
    @Published var intervalSec: Int {
        didSet { defaults.set(intervalSec, forKey: "interval") }
    }
    /// 目标取件码
    @Published var target: String {
        didSet { defaults.set(target, forKey: "target") }
    }
    /// 待找队列：排在当前目标后面、还没轮到的码（队头 = 下一个）。
    @Published var pending: [String] {
        didSet { defaults.set(pending, forKey: "pending") }
    }
    /// 命中后语音播报
    @Published var voiceEnabled: Bool {
        didSet { defaults.set(voiceEnabled, forKey: "voiceEnabled") }
    }

    static let intervalOptions = [2, 3, 5, 8]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.string(forKey: "engineMode") ?? ""
        self.engineMode = EngineMode(rawValue: raw) ?? .onDevice
        self.cloudBaseURL = defaults.string(forKey: "cloudBaseURL") ?? "https://api.minimaxi.com"
        self.cloudAPIKey = defaults.string(forKey: "cloudAPIKey") ?? ""
        self.cloudModel = defaults.string(forKey: "cloudModel") ?? "MiniMax-VL-01"
        self.cloudImageFirst = defaults.bool(forKey: "cloudImageFirst")
        let savedInterval = defaults.integer(forKey: "interval")
        self.intervalSec = SettingsStore.intervalOptions.contains(savedInterval) ? savedInterval : 3
        self.target = defaults.string(forKey: "target") ?? ""
        self.pending = (defaults.stringArray(forKey: "pending") ?? [])
            .filter { Self.validate($0) != nil }
        // 默认开；只有明确关过才关
        self.voiceEnabled = defaults.object(forKey: "voiceEnabled") == nil
            ? true
            : defaults.bool(forKey: "voiceEnabled")
    }

    /// 校验并规范化取件码：4 位数字、拒绝 0000。
    /// 合法时返回清洗后的码，非法返回 nil。
    static func validate(_ raw: String) -> String? {
        // 只认 ASCII 数字：Character.isNumber 会放行全角「１２３４」、上标「²²²²」、
        // 阿拉伯-印度数字「٢٧٩٠」，而 Matcher.normalizeCode 只认 ASCII ——
        // 放进来就是一个永远匹配不上的目标码（漏判），还会把非 ASCII 存进 UserDefaults。
        let clean = raw.filter { $0.isASCII && $0.isNumber }
        guard clean.count == 4 else { return nil }
        // 「零零零零」会被中文数字解析成 0000，这是个合理的拒答
        guard clean != "0000" else { return nil }
        return clean
    }

    /// 校验并设置目标码。取件码固定 4 位，宁可明确报错也不要截断成另一个码。
    /// - Returns: 是否设置成功
    @discardableResult
    func applyTarget(_ raw: String) -> Bool {
        guard let clean = Self.validate(raw) else { return false }
        target = clean
        return true
    }

    /// 把一个码追加到待找队列尾部。去重：和当前目标相同、或已在队列里的不重复排。
    @discardableResult
    func addToPending(_ raw: String) -> Bool {
        guard let clean = Self.validate(raw) else { return false }
        guard clean != target, !pending.contains(clean) else { return false }
        pending.append(clean)
        return true
    }

    /// 把一个码插到待找队列**队头**（换目标时安置被顶下来的旧目标，保证不丢码）。
    func prependToPending(_ raw: String) {
        guard let clean = Self.validate(raw) else { return }
        guard clean != target else { return }
        pending.removeAll { $0 == clean }
        pending.insert(clean, at: 0)
    }

    /// 从待找队列移除指定码。
    func removeFromPending(_ code: String) {
        pending.removeAll { $0 == code }
    }

    /// 取出队头作为下一个目标。
    func popPending() -> String? {
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst()
    }

    func clearTarget() {
        target = ""
        pending = []
    }
}
