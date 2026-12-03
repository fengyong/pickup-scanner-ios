import Foundation

/// 语音指令解析：中文数字转换 + 指令分类。
///
/// 移植自小程序 `miniprogram/utils/speech.js` 的纯逻辑部分，
/// 语义必须逐条对齐——尤其是「换码必须带查询词」「广播称呼语守卫」
/// 这两道防误报闸门，方向永远是宁可漏判绝不误报。
enum SpeechParser {

    // MARK: - 中文数字

    static let cnDigit: [Character: Int] = [
        "零": 0, "〇": 0, "一": 1, "幺": 1, "二": 2, "两": 2, "俩": 2, "三": 3,
        "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
    ]
    static let cnUnit: [Character: Int] = [
        "十": 10, "百": 100, "千": 1000, "万": 10000, "亿": 100000000,
    ]

    /// 判断整串是否都是「零一二三…九」这种逐位读的数字
    static func isDigitByDigit(_ str: String?) -> Bool {
        guard let str, !str.isEmpty else { return false }
        for ch in str where cnDigit[ch] == nil { return false }
        return true
    }

    /// 中文数字 → 阿拉伯数字
    ///   "二七九零"     -> "2790"   （逐位读法，取件码最常见）
    ///   "二千七百九十" -> "2790"   （普通读法）
    ///   "一万二"       -> "12000"  （万后面的裸数字按千位算）
    static func chineseToArabic(_ str: String?) -> String {
        guard let str, !str.isEmpty else { return "" }
        // 逐位读法：全是数字字且不含单位字
        if isDigitByDigit(str) {
            return String(str.map { Character(String(cnDigit[$0]!)) })
        }
        // 普通读法：带十百千万亿
        var total = 0        // 已结算的万/亿级
        var section = 0      // 当前小节
        var current = 0      // 当前数字
        var seen = false
        var afterBigUnit = false  // 刚经过「万/亿」，后面若出现裸数字则按千位计
        for ch in str {
            if let d = cnDigit[ch] {
                current = d
                seen = true
            } else if let unit = cnUnit[ch] {
                if unit == 10000 || unit == 100000000 {
                    // 万/亿 前面必须真的有数字，否则「万」「亿」这种孤字不是数
                    if section == 0 && current == 0 { return "" }
                    section = (section + current) * unit
                    total += section
                    section = 0
                    current = 0
                    afterBigUnit = true
                } else {
                    // 「十五」这种省略了「一」的写法
                    if current == 0 { current = 1 }
                    section += current * unit
                    current = 0
                    afterBigUnit = false
                }
                seen = true
            } else {
                return ""
            }
        }
        if !seen { return "" }
        if afterBigUnit && current != 0 { current *= 1000 }
        return String(total + section + current)
    }

    // MARK: - 指令词表

    static let stopWords = ["停止", "停下", "停", "别找", "不要找了", "不找了", "退出", "结束"]
    static let resetWords = ["重新", "重来", "再来", "重置", "换一个", "清空", "错了"]
    /// 查询词。**只收多字的**：单字「找」「查」在驿站广播、背景音里出现概率极高。
    static let queryWords = ["查询", "查找", "查一下", "查下", "找一下", "找下", "看看", "帮我找", "我要查", "我要找"]
    /// 加码词：往待找队列里追加一个码（「加一个6742」「还要找6742」）。
    /// 同样只收多字词，且排在查询词之后判断——「我要查询2790再加一个6742」按查询处理。
    static let addWords = ["再加一个", "加一个", "加个", "再加", "还要找", "还要查", "也找一个", "也找"]
    /// 广播称呼语。第二/第三人称的称呼几乎只可能来自驿站广播或旁人说话。
    /// 这道守卫**只拒不放**，方向上永远是漏判，符合「宁可漏判绝不误报」。
    static let broadcastAddress = ["您", "各位", "顾客", "客户", "大家", "请到", "前来"]

    /// 找出句子里第一个查询词的位置（没有则 -1）。
    static func findQueryAt(_ text: String) -> Int {
        findWordAt(text, words: queryWords)
    }

    /// 找出一组词里最早出现的位置（没有则 -1）。
    static func findWordAt(_ text: String, words: [String]) -> Int {
        var at = -1
        for w in words {
            if let r = text.range(of: w) {
                let idx = text.distance(from: text.startIndex, to: r.lowerBound)
                if at == -1 || idx < at { at = idx }
            }
        }
        return at
    }

    // MARK: - 抽码

    /// 从一段话里抽出取件码。
    /// - Parameter preferAfter: 优先取这个位置之后出现的数字。不传时按查询词位置计算。
    /// - Parameter strictAfter: 严格模式：只认 preferAfter **之后**的数字，找不到不回退全文。
    ///   已经有目标码时必须开这个——回退会把句子里跟指令无关的数字当成用户要查的码。
    /// - Returns: 形如 '2790'，抽不到返回 ''
    static func extractCode(_ text: String?, preferAfter: Int? = nil, strictAfter: Bool = false) -> String {
        guard let text, !text.isEmpty else { return "" }
        let prefer = preferAfter ?? findQueryAt(text)
        let strict = strictAfter

        // 1) 阿拉伯数字
        var arabic: [(value: String, index: Int)] = []
        for m in numberMatches(text, pattern: "[0-9]+") {
            arabic.append(m)
        }

        if let four = pickFirst(arabic, preferAfter: prefer, strict: strict, ok: { $0.count == 4 }) {
            return four
        }

        // 2) 3~6 位的阿拉伯数字：不是合法取件码，但能让上层给出
        //    「取件码应该是四位数字」这种更准确的提示，而不是「没听清」
        if let loose = pickFirst(arabic, preferAfter: prefer, strict: strict, ok: { $0.count >= 3 && $0.count <= 6 }) {
            return loose
        }

        // 3) 中文数字串
        var cands: [(value: String, index: Int)] = []
        for m in numberMatches(text, pattern: "[零〇一幺二两俩三四五六七八九十百千万亿]+") {
            let s = m.value
            // 单个「一」「下」这类不算（来自「查一下」）
            if s.count < 2 { continue }
            let num = chineseToArabic(s)
            if num.isEmpty { continue }
            if !chineseCodeOk(s, num) { continue }
            cands.append((value: num, index: m.index))
        }
        if !cands.isEmpty {
            if prefer >= 0 {
                for c in cands where c.index > prefer {
                    return c.value
                }
                // 严格模式：查询词之后没有可用的中文数字，就当没抽到，不回退
                if strict { return "" }
            }
            return cands[0].value
        }
        return ""
    }

    /// 带位置的正则匹配。
    private static func numberMatches(_ text: String, pattern: String) -> [(value: String, index: Int)] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            (value: ns.substring(with: $0.range), index: $0.range.location)
        }
    }

    /// 从带位置的候选里挑第一个满足条件的值。
    /// 有 preferAfter 时先在它之后找；strict 时找不到就返回 nil，**不回退全文**。
    private static func pickFirst(
        _ list: [(value: String, index: Int)],
        preferAfter: Int,
        strict: Bool,
        ok: (String) -> Bool
    ) -> String? {
        if preferAfter >= 0 {
            for item in list where item.index > preferAfter && ok(item.value) {
                return item.value
            }
            // 严格模式：查询词之后没有符合条件的数字，就当没抽到。
            // 不回退到全文 —— 回退正好会命中「编号 6666，请到货架查找」这种句子。
            if strict { return nil }
        }
        for item in list where ok(item.value) {
            return item.value
        }
        return nil
    }

    /// 中文读法能不能当成 4 位取件码。
    /// 只接受两种：逐位读法（二七九零）、带十/百的读法（二千七百九十）。
    /// 明确拒绝整千简写（一千 / 两千）和歧义省略读法（两千七）——猜错就是去拿别人的件。
    static func chineseCodeOk(_ str: String, _ num: String) -> Bool {
        if num.count != 4 { return false }
        if isDigitByDigit(str) { return true }
        return str.contains("十") || str.contains("百")
    }

    /// 收集一段话里**所有** 4 位取件码（阿拉伯 + 中文逐位/十百读法），按出现顺序去重。
    /// 多件口令「我要查询2790和6742」靠它一次拿全；上限 6 个防刷屏。
    /// - Parameter after: 只认这个位置**之后**的码；-1 表示全文。
    ///   已经有目标码时必须传查询词位置——回退会把句子里跟指令无关的数字当成码。
    static func extractAllCodes(_ text: String?, after: Int = -1) -> [String] {
        guard let text, !text.isEmpty else { return [] }
        var cands: [(value: String, index: Int)] = []
        for m in numberMatches(text, pattern: "[0-9]+") where m.value.count == 4 {
            cands.append(m)
        }
        for m in numberMatches(text, pattern: "[零〇一幺二两俩三四五六七八九十百千万亿]+") {
            // 单个「一」「下」这类不算（来自「查一下」）
            guard m.value.count >= 2 else { continue }
            let num = chineseToArabic(m.value)
            guard num.count == 4, chineseCodeOk(m.value, num) else { continue }
            cands.append((value: num, index: m.index))
        }
        var seen = Set<String>()
        return Array(
            cands
                .sorted { $0.index < $1.index }
                .filter { after < 0 || $0.index > after }
                .filter { seen.insert($0.value).inserted }
                .prefix(6)
                .map(\.value)
        )
    }

    // MARK: - 指令分类

    enum Action: String {
        case query
        case add
        case stop
        case reset
        case unknown
    }

    struct Command: Equatable {
        var action: Action
        var code: String
        /// 一句话里抽到的**全部** 4 位码（多件口令时 >1 个，第一个是目标，其余进队列）。
        /// 宽松码（3~6 位）不会出现在这里——宽松码只用于给 code 一个更准的报错提示。
        var codes: [String]
        var raw: String

        init(action: Action, code: String, codes: [String] = [], raw: String) {
            self.action = action
            self.code = code
            self.codes = codes
            self.raw = raw
        }
    }

    /// 解析一句话，判断用户想干什么。
    /// - Parameter hasTarget: 当前是否已经有目标码。
    ///   已经有了的话，光报一个 4 位数字**不足以**改目标码——
    ///   「您有一个包裹待取，编号 2790」这种无关的话会把用户刚设好的码覆盖掉，
    ///   造成一次货真价实的误报。此时必须出现查询词才允许改。
    static func parseCommand(_ text: String?, hasTarget: Bool = false) -> Command {
        let t = text ?? ""
        var res = Command(action: .unknown, code: "", raw: t)

        // 否定句不算停止指令：「不要停」「别停」「不用停了」「不要退出」
        let negatedStop = (try? NSRegularExpression(
            pattern: "(?:不要|别|勿|不用|先别|不能|没必要)\\s*(?:再|继续)?\\s*(?:停|停止|停下|退出|结束)"
        ))?.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil

        // 否定句不算加码指令：「别再找了」「不要再加了」「不用查了」
        let negatedAdd = (try? NSRegularExpression(
            pattern: "(?:不要|别|勿|不用|先别|不能|没必要)\\s*(?:再|继续)?\\s*(?:加|找|查)"
        ))?.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil

        // 查询词的位置：用来决定「优先取它后面的那个 4 位数字」
        let queryAt = findQueryAt(t)

        // 已经有目标码时，抽码**只认查询词之后的那个**，不回退到全文。
        let code = extractCode(t, preferAfter: queryAt, strictAfter: hasTarget)

        // 明确的停止指令优先。
        // 必须排在查询判断之前，否则「别找了」里的单字「找」会被当成查询词。
        if !negatedStop {
            for w in stopWords where t.contains(w) {
                res.action = .stop
                return res
            }
        }

        // 广播称呼语：只在「已经有目标码」时守。
        // 改一个已经设好的目标码是高风险动作（会把搜索指向别人的件）；
        // 还没有目标码时，从「编号 6742，请到货架查找」这种句子里建目标是刻意保留的行为。
        if hasTarget {
            for w in broadcastAddress where t.contains(w) {
                return res
            }
        }

        // 有查询词 → 查询。
        // 「不要停，我要查询 6742」属于这一类：既不能停，也不能丢掉 6742。
        // 多件口令「我要查询2790和6742」：codes 拿全，第一个是目标、其余进队列。
        if queryAt != -1 {
            if code.isEmpty {
                // 已经有目标码时，光有查询词不够：查询词之后必须真的跟着一个码。
                if hasTarget { return res }
                res.action = .query
                return res
            }
            res.action = .query
            res.code = code
            var list = extractAllCodes(t, after: queryAt)
            if list.isEmpty, !hasTarget {
                // 和 extractCode 同一条回退规则：查询词之后没有码时，非严格模式回退全文
                list = extractAllCodes(t)
            }
            // 只收 4 位精确码；code 还可能是 3~6 位的宽松码（只用于更准的报错提示），
            // 那种不能混进 codes——宽松码从来不该被排进队列。
            res.codes = list
            return res
        }

        // 清空词 → 清空目标与队列。
        // 必须排在加码词之前：加码词是本版新增的，原版没有它，
        // 「货架不要再来还要查」这种句子在原版是清空。排在后面会被加码词抢走，
        // 把一次清空变成「加码 / 设目标」——方向上是误报。
        for w in resetWords where t.contains(w) {
            res.action = .reset
            return res
        }

        // 加码词 → 追加到待找队列。
        // 排在查询之后：查询词和加码词同时出现时按查询处理。
        // 已有目标码时加码词后面必须真的跟着一个码（与查询的 A3 闸门同口径）。
        if !negatedAdd {
            let addAt = findWordAt(t, words: addWords)
            if addAt != -1 {
                let addCode = extractCode(t, preferAfter: addAt, strictAfter: hasTarget)
                if addCode.isEmpty, hasTarget {
                    return res
                }
                res.action = .add
                res.code = addCode
                return res
            }
        }

        // 只报了一个 4 位码：只有在「还没有目标码」时才算查询。
        if !code.isEmpty, !hasTarget {
            res.action = .query
            res.code = code
            res.codes = extractAllCodes(t)
        }
        return res
    }
}
