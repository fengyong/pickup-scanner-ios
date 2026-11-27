import Foundation

/// 取件码匹配 + 多帧投票。
///
/// 移植自小程序 `miniprogram/utils/matcher.js`，语义必须逐条对齐：
///   1. 形近折叠（O/0、I/1…）只用于「疑似」，完全一致才算强命中。
///   2. 抽码绝不切窗——11 位手机号切出的 4 位段是稳定误报源。
///   3. 多帧投票过滤视觉模型的偶发幻觉。
enum Matcher {

    // MARK: - 归一化

    /// 形近字符折叠表：把容易互相误认的字符统一成数字形态。
    /// 这张表是**误报方向**的闸门：表里每多一个字母，就多一类会被当成取件码的误读。
    static let confusable: [Character: Character] = [
        "O": "0", "Q": "0", "D": "0",
        "I": "1", "L": "1", "J": "1", "T": "1",
        "Z": "2",
        "S": "5",
        "G": "6",
        "B": "8",
    ]

    /// 取件码归一化：转大写，只保留 ASCII 字母与数字。
    /// 注意这里**保留字母**，这样才能区分「完全一致」和「形近」。
    static func normalizeCode(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        return raw.uppercased().filter { ($0 >= "0" && $0 <= "9") || ($0 >= "A" && $0 <= "Z") }
    }

    /// 把形近字母折叠成数字形态，用于「疑似匹配」比较。
    /// 只要串里有任何一个折叠不了的字母，就返回空串（不做形近比较）。
    /// 例："279O" → "2790"；"CLF520" → ""（不参与形近比较）
    static func foldToDigits(_ raw: String?) -> String {
        let s = normalizeCode(raw)
        if s.isEmpty { return "" }
        var out = ""
        for ch in s {
            if ch >= "0", ch <= "9" {
                out.append(ch)
            } else if let folded = confusable[ch] {
                out.append(folded)
            } else {
                return ""
            }
        }
        return out
    }

    /// 只保留数字
    static func digitsOnly(_ raw: String?) -> String {
        guard let raw else { return "" }
        return raw.filter { $0.isNumber }
    }

    // MARK: - 抽码

    /// 从视觉模型 / OCR 返回的文本里抽取所有 4 位取件码。
    ///
    /// 规则和原版 `extractCodes` 完全一致（含规则 0 的手机号抹除）。
    /// 假码一旦撞上用户的目标码，会被多帧投票累计成误报命中——宁可漏判，不能误报。
    static func extractCodes(_ text: String?) -> [String] {
        guard let text, !text.isEmpty else { return [] }
        var seen = Set<String>()
        var out: [String] = []

        func push(_ code: String) {
            if !code.isEmpty, !seen.contains(code) {
                seen.insert(code)
                out.append(code)
            }
        }

        // 规则 0：先把「被分隔符连成一串的长号码」抹掉。
        //
        // 面单上的收件人手机号几乎总是打码的（138****2790）。`*` / 空格 / 连字符
        // 把 11 位号码切成看起来独立的 4 位段，直接绕过「绝不切窗」这条原则。
        // 这种假码在**每一帧都稳定出现**，多帧投票根本过滤不掉。
        //
        // 两条不能违反的约束：
        //   1. 抹除不能连累旁边的真码（货架前缀「7-9-7252」里的码必须活着）。
        //   2. 抹除不能凭空造出新的候选码——占位用字母 'X'（不在形近表里），
        //      token 只会变长被规则 1 拒掉，不会变短成新的 4 位候选。
        var s = replaceDigitRuns(in: text)

        // 规则 1：独立词，长度 4。
        //   - 4 位数字 → 取（4547）
        //   - 3 位数字 + 1 个**末位**字母 → 取（279O，模型把 0 读成 O）
        //   - 4 个纯字母 → 不取（MUJI 不是码）
        //   - **首位字母** → 不取（B234 是货架标签「B 区 234 号」，不是取件码）
        //
        // 为什么首位字母一定要拒：confusable 里 B→8、D→0、G→6、S→5，
        // 一旦放行，用户找 8234 时站在 B 区货架前就会把货架标签当成他的件。
        for token in matches(of: "[0-9A-Za-z]+", in: s) {
            guard token.count == 4 else { continue }
            let digits = token.filter { $0.isNumber }.count
            if digits == 4 {
                push(token)
            } else if digits == 3, isTrailingLetterToken(token) {
                push(token)
            }
        }

        // 规则 2：独立数字段里长度恰好为 4 的。
        // 不能用 /\d{4}/g 切窗 —— 那会把 13800138000 切成 1380 和 0138 两个假码。
        for seg in matches(of: "[0-9]+", in: s) where seg.count == 4 {
            push(seg)
        }

        // 规则 3：被空白拆开的 4 位码（'279 0' / '2 7 9 0'）。
        // 只有当整段「空白分隔的数字串」加起来正好 4 位时才合并 ——
        // 否则 '2790 7252'（共 8 位）会被并成一段，两个码一起丢掉。
        for run in matches(of: "[0-9]+(?:[ \\t]+[0-9]+)*", in: s) {
            let d = digitsOnly(run)
            if d.count == 4 { push(d) }
        }

        return out
    }

    /// `3 位数字 + 1 个末位字母`（如 279O）——只认末位字母形态。
    private static func isTrailingLetterToken(_ t: String) -> Bool {
        guard t.count == 4 else { return false }
        let chars = Array(t)
        for i in 0..<3 where !(chars[i] >= "0" && chars[i] <= "9") { return false }
        let last = chars[3]
        return last >= "A" && last <= "Z" || last >= "a" && last <= "z"
    }

    /// 规则 0 的核心：扫描「数字组 + 分隔符 + 数字组…」的连续串并按规则抹除。
    private static func replaceDigitRuns(in text: String) -> String {
        let pattern = "[0-9]+(?:[ \\t\\n\\r*\\-＊./·]+[0-9]+)*"
        let sepsPattern = "[ \\t\\n\\r*\\-＊./·]+"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }

        let ns = text as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > last {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            }
            out += transformRun(ns.substring(with: m.range), sepsPattern: sepsPattern)
            last = m.range.location + m.range.length
        }
        if last < ns.length {
            out += ns.substring(with: NSRange(location: last, length: ns.length - last))
        }
        return out
    }

    /// 把一个「数字组/分隔符/数字组…」串按规则抹除。
    /// 返回 'X' 表示整串抹掉；返回原串表示保留。
    private static func transformRun(_ run: String, sepsPattern: String) -> String {
        // 拆成「组 / 分隔符 / 组 / 分隔符 …」，才能知道哪两个组被 '*' 连在一起
        var groups: [String] = []
        var seps: [String] = []
        var pieces: [String] = []   // 原顺序：组、分隔符交替
        let ns = run as NSString
        var last = 0
        if let re = try? NSRegularExpression(pattern: sepsPattern) {
            for m in re.matches(in: run, range: NSRange(location: 0, length: ns.length)) {
                if m.range.location > last {
                    let g = ns.substring(with: NSRange(location: last, length: m.range.location - last))
                    groups.append(g)
                    pieces.append(g)
                }
                let s = ns.substring(with: m.range)
                seps.append(s)
                pieces.append(s)
                last = m.range.location + m.range.length
            }
        }
        if last < ns.length {
            let g = ns.substring(from: last)
            groups.append(g)
            pieces.append(g)
        }

        var hasMask = false
        var allFour = true
        var hasLong = false
        var total = 0
        var prefixDigits = 0
        for (i, g) in groups.enumerated() {
            total += g.count
            if g.count != 4 { allFour = false }
            // 7 位以上的组是号码的碎片（1380013 / 13800138000），不是码
            if g.count >= 7 { hasLong = true }
            if i < groups.count - 1 { prefixDigits += g.count }
        }
        for s in seps where s.contains("*") || s.contains("＊") {
            hasMask = true
        }
        let lastLen = groups.last?.count ?? 0

        // 打码号码、长号码碎片：整串抹掉
        if hasMask || hasLong { return "X" }

        // 全是 4 位组：这是若干个码（'2790 7252'），不是半个号码
        if allFour { return run }

        // 货架前缀形式：「12-9-7252」—— 只留最后那个码，前缀抹掉。
        // 排除条件保证不会放过手机号碎片：手机号拆开是 3+4+4，前缀至少 7 位。
        if lastLen == 4, prefixDigits <= 4 {
            var shelf: [String] = []
            for (i, p) in pieces.enumerated() {
                // 奇数位是分隔符，原样保留；偶数位是组，非末组换成 'X'
                if i % 2 == 0 {
                    shelf.append(i == pieces.count - 1 ? p : "X")
                } else {
                    shelf.append(p)
                }
            }
            return shelf.joined()
        }

        // 其余「加起来 >= 7 位」的数字串：整串抹掉
        if total >= 7 { return "X" }

        // 短的数字串（'279'、'2 7 9 0'）不是号码，保留
        return run
    }

    /// 正则取全部匹配子串。
    static func matches(of pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
    }

    // MARK: - 匹配

    /// 这个候选能不能参与形近比较。
    /// 只认「3 位数字 + 1 个**末位**字母」—— 模型把 0 读成 O 时的形态（279O）。
    /// 首位字母（B234 货架标签）不参与：放行就会把货架标签折叠成用户的取件码。
    static func isShapeCandidate(_ c: String) -> Bool {
        isTrailingLetterToken(normalizeCode(c))
    }

    /// 判定某个候选码是否就是目标码。
    /// - exact = 完全一致
    /// - shape = 形近（模型把 0 念成 O 这类），算命中但置信度低
    static func matchCode(_ target: String?, _ candidate: String?) -> FrameMatch {
        let t = normalizeCode(target)
        let c = normalizeCode(candidate)
        if t.isEmpty || c.isEmpty { return .miss }

        if t == c { return FrameMatch(hit: true, tier: .exact, code: c, score: 1) }

        // 形近降级：把字母形态的数字折叠后再比一次。
        // 但只有末位字母的候选能参与（见 isShapeCandidate）。
        if !isShapeCandidate(c) { return .miss }
        let td = foldToDigits(t)
        let cd = foldToDigits(c)
        if !td.isEmpty, td == cd {
            return FrameMatch(hit: true, tier: .shape, code: c, score: 0.85)
        }
        return .miss
    }

    /// 在一帧识别结果里找目标码。精确命中优先于形近命中。
    static func findInFrame(_ target: String?, codes: [String]) -> FrameMatch {
        var shape = FrameMatch.miss
        for code in codes {
            let r = matchCode(target, code)
            if r.tier == .exact { return r }
            if r.tier == .shape { shape = r }
        }
        return shape
    }
}

// MARK: - 结果类型

enum MatchTier: String {
    case exact
    case shape
    case none = ""
}

struct FrameMatch: Equatable {
    var hit: Bool
    var tier: MatchTier
    var code: String?
    var score: Double

    static let miss = FrameMatch(hit: false, tier: .none, code: nil, score: 0)
}

/// 把一帧的识别结果规整成投票用的等级。
func toTier(_ found: Bool) -> MatchTier { found ? .exact : .none }

func toTier(_ found: FrameMatch) -> MatchTier {
    guard found.hit else { return .none }
    return found.tier == .none ? .none : found.tier
}

func toTier(_ tier: String) -> MatchTier {
    tier == "exact" ? .exact : (tier == "shape" ? .shape : .none)
}

// MARK: - 投票器

/// 滑动窗口投票器。
///
/// 连续 window 帧里至少 threshold 帧出现目标码才判定命中。
/// 作用是过滤视觉模型的偶发幻觉——连续 3 帧都错成同一个假码的概率极低。
///
/// **分级阈值**：形近命中本身就更不可靠，
/// 所以整个窗口里一次精确匹配都没有时，用更严的 shapeThreshold（默认 4/5）。
/// 一旦出现过精确匹配，就一直按普通阈值（3/5）算。
struct VoteCounter {
    var window: Int
    var threshold: Int
    var shapeThreshold: Int
    private(set) var tiers: [MatchTier] = []
    /// 本轮是否出现过精确命中（一旦为真，阈值就固定在普通阈值上）
    private(set) var sawExact = false

    init(window: Int = VoteConfig.window,
         threshold: Int = VoteConfig.threshold,
         shapeThreshold: Int = VoteConfig.shapeThreshold) {
        self.window = window
        self.threshold = threshold
        self.shapeThreshold = shapeThreshold
    }

    mutating func reset() {
        tiers = []
        sawExact = false
    }

    /// 记录一帧结果，返回是否已经达到命中阈值。
    @discardableResult
    mutating func push(_ tier: MatchTier) -> Bool {
        if tier == .exact { sawExact = true }
        tiers.append(tier)
        if tiers.count > window { tiers.removeFirst() }
        return count() >= effectiveThreshold()
    }

    @discardableResult
    mutating func push(_ found: FrameMatch) -> Bool {
        push(toTier(found))
    }

    @discardableResult
    mutating func push(_ hit: Bool) -> Bool {
        push(toTier(hit))
    }

    /// 窗口里命中（含形近）的帧数
    func count() -> Int {
        tiers.filter { $0 != .none }.count
    }

    /// 窗口里精确命中的次数
    func exactCount() -> Int {
        tiers.filter { $0 == .exact }.count
    }

    /// 当前生效的阈值。只要见过精确命中就用普通阈值；否则（全是形近）用更严的那个。
    func effectiveThreshold() -> Int {
        if sawExact || exactCount() > 0 { return threshold }
        return shapeThreshold
    }

    /// 当前窗口内的命中比例 0~1，用于界面显示置信进度
    func ratio() -> Double {
        if tiers.isEmpty { return 0 }
        let thr = effectiveThreshold()
        if thr == 0 { return 0 }
        return min(1, Double(count()) / Double(thr))
    }

    struct Transition: Equatable {
        var triggered: Bool
        var justCrossed: Bool
        var count: Int
        var threshold: Int
    }

    /// 推进一帧，同时给出「是否命中」和「是否刚好越过阈值」。
    ///
    /// justCrossed 很重要：命中提示只在跨过阈值的那一帧触发一次，
    /// 否则码一直可见时会每帧重复播报。
    /// 阈值比较用的是**推进前**的阈值：形近窗口攒到 3 票还没到 4 票门槛，
    /// 下一帧来了精确命中时门槛会从 4 降到 3 —— 这时候必须提醒。
    mutating func pushWithTransition(_ found: FrameMatch) -> Transition {
        pushWithTransition(toTier(found))
    }

    mutating func pushWithTransition(_ tier: MatchTier) -> Transition {
        let prev = count()
        let prevThreshold = effectiveThreshold()
        let triggered = push(tier)
        return Transition(
            triggered: triggered,
            justCrossed: triggered && prev < prevThreshold,
            count: count(),
            threshold: effectiveThreshold()
        )
    }
}
