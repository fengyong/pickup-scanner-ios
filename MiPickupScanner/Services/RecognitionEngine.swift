import Foundation
import Vision

/// 一个识别出的候选码 + 它在原图上的包围盒（归一化、左上原点；云端引擎没有坐标时为 nil）。
struct CodeCandidate {
    let code: String
    let box: CGRect?
}

/// 识别引擎抽象：从一帧图片里找出所有 4 位取件码候选。
protocol RecognitionEngine {
    var displayName: String { get }
    /// 返回这一帧看到的所有候选码（含形近形态如 279O），已过 Matcher.extractCodes。
    func recognizeCodes(in image: CGImage) async throws -> [CodeCandidate]
}

enum RecognitionError: LocalizedError {
    case notConfigured(String)
    case http(Int, String)
    case badResponse(String)
    case upstream(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured(let s): return s
        case .http(let code, let body): return "HTTP \(code): \(body)"
        case .badResponse(let s): return "响应不对：\(s)"
        case .upstream(let s): return s
        }
    }
}

// MARK: - 本机 Vision 引擎

/// Apple Vision 多尺度切块识别。
///
/// 实测（fixtures/pile.jpg 真实快递堆，9 个真值码）：
///   整帧一次 5/9；单路切块 6~8/9；多尺度并集桌面 macOS 9/9、iOS 模拟器 8/9
///   （模拟器漏掉的 4547 是全图最小最歪的标签）。误报由「完全一致才命中
///   + 多帧投票」过滤，漏报方向可接受（用户换角度重扫）。
struct VisionRecognitionEngine: RecognitionEngine {
    let displayName = "本机识别"

    func recognizeCodes(in image: CGImage) async throws -> [CodeCandidate] {
        // 保险：任何调用方传进来的图先做识别预处理（长边 1600 + 灰度），
        // 全分辨率彩色帧切块放大会把内存和耗时炸上天；取件码只需要明暗对比。
        let base = ImageTool.preprocessForOCR(image)
        let baseW = CGFloat(base.width), baseH = CGFloat(base.height)
        // 多尺度并集：整帧（大标签）+ 2×2 / 3×3 / 4×4 切块放大（小标签、歪标签）。
        // 实测（真实快递堆照片，9 个真值码）：单路 5~8/9，多尺度并集 8~9/9。
        var pieces: [ImageTool.TileInfo] = [
            ImageTool.TileInfo(image: base, x: 0, y: 0, width: base.width, height: base.height),
        ]
        pieces += ImageTool.tilesWithMeta(base, rows: 2, cols: 2, scale: 2)
        pieces += ImageTool.tilesWithMeta(base, rows: 3, cols: 3, scale: 2.5)
        pieces += ImageTool.tilesWithMeta(base, rows: 4, cols: 4, scale: 2)

        // VNImageRequestHandler.perform 是**阻塞**调用，不能放进 Swift
        // 协作线程池（TaskGroup）——并发阻塞任务会把线程池占满，表现为
        // QoS 倒置死等；也不能在调用方线程上直接跑 concurrentPerform——
        // ScanViewModel 从主 Actor await 进来，会把 UI 冻住整整一轮识别。
        // 两段式：整体丢到 GCD 后台队列，块内再用 concurrentPerform 并行。
        let lines: [(text: String, box: CGRect, tile: Int)] = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let lock = NSLock()
                var all: [(text: String, box: CGRect, tile: Int)] = []
                DispatchQueue.concurrentPerform(iterations: pieces.count) { i in
                    let read = Self.readObservations(from: pieces[i].image)
                    lock.lock()
                    for r in read {
                        all.append((r.text, r.box, i))
                    }
                    lock.unlock()
                }
                cont.resume(returning: all)
            }
        }

        // **逐行**抽码再取并集，不能把所有行拼成一串再抽：
        // 抽码规则 0 会把「分隔符连成一串的长号码」整段抹掉，而行与行之间
        // 本来毫无关系——拼起来后上一行结尾的 2790 会和下一行开头的 56731
        // 被 \n（规则 0 的合法分隔符）连成 9 位「号码」一起抹掉，真码被误伤。
        // 命中画框需要坐标：码的包围盒取「首次抽到它的那一行」的盒子，从块内
        // 坐标换算回原图（换算只用块的裁剪位置和尺寸，块内放大倍数在分子分母
        // 上抵消，不需要记录 scale）。
        var seen = Set<String>()
        var out: [CodeCandidate] = []
        for line in lines {
            for code in Matcher.extractCodes(line.text) where !seen.contains(code) {
                seen.insert(code)
                let tile = pieces[line.tile]
                // Vision 的 boundingBox 归一化、左下原点 → 原图归一化、左上原点
                let nx = (CGFloat(tile.x) + line.box.minX * CGFloat(tile.width)) / baseW
                let nyTop = (CGFloat(tile.y) + (1 - line.box.maxY) * CGFloat(tile.height)) / baseH
                let nw = line.box.width * CGFloat(tile.width) / baseW
                let nh = line.box.height * CGFloat(tile.height) / baseH
                out.append(CodeCandidate(code: code, box: CGRect(x: nx, y: nyTop, width: nw, height: nh)))
            }
        }
        return out
    }

    /// 单图 OCR。usesLanguageCorrection 必须关：取件码是数字串，
    /// 「纠错」会把 5673 改成常见词，正好毁掉取件码。
    static func readText(from image: CGImage) -> [String] {
        readObservations(from: image).map(\.text)
    }

    /// 单图 OCR，带每个文本行的包围盒。
    /// 返回的 box 归一化于**这张图**、左下原点（Vision 原始口径），由调用方换算。
    static func readObservations(from image: CGImage) -> [(text: String, box: CGRect)] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        if #available(iOS 16.0, *) {
            req.revision = VNRecognizeTextRequestRevision3
        }
        req.recognitionLanguages = ["zh-Hans", "en-US"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([req])
        } catch {
            return []
        }
        return (req.results ?? []).compactMap { result in
            guard let top = result.topCandidates(1).first else { return nil }
            return (top.string, result.boundingBox)
        }
    }

    /// 在一张（彩色）图上定位某个码的包围盒。云端引擎没有坐标，命中存图时
    /// 用它兜底：全帧 OCR 一次，找到抽出的码和目标一致的行就返回其包围盒
    /// （归一化、左上原点，可直接交给 HitPhotoAnnotator）。找不到返回 nil。
    static func locateCode(_ code: String, in image: CGImage) async -> CGRect? {
        let gray = ImageTool.grayscale(ImageTool.downscale(image, longEdge: 1600))
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let targetFolded = Matcher.foldToDigits(code)
                var hit: CGRect?
                for o in Self.readObservations(from: gray) {
                    let codes = Matcher.extractCodes(o.text)
                    let matched = codes.contains { c in
                        c == code || (!targetFolded.isEmpty && Matcher.foldToDigits(c) == targetFolded)
                    }
                    if matched {
                        hit = CGRect(
                            x: o.box.minX, y: 1 - o.box.maxY,
                            width: o.box.width, height: o.box.height
                        )
                        break
                    }
                }
                cont.resume(returning: hit)
            }
        }
    }
}

// MARK: - 云端 VLM 引擎

/// OpenAI 兼容 / MiniMax 视觉模型识别（原版路线：实测 9~10/10）。
/// Key 只存在用户自己的配置里；错误信息回传前统一脱敏。
struct CloudRecognitionEngine: RecognitionEngine {
    struct Config {
        var baseURL: String = "https://api.minimaxi.com"
        var apiKey: String = ""
        var model: String = "MiniMax-VL-01"
        /// 某些模型要求图片放在文字前面
        var imageFirst: Bool = false
        var timeout: TimeInterval = 25
    }

    let displayName = "云端识别"
    let config: Config

    /// 和原版云函数 PROMPT 一字不差：货架前缀「7-9-7252」的示例是抽码规则的关键锚点。
    static let prompt = [
        "这是一张快递站堆放的照片。",
        "请找出所有快递白色标签上印着的 4 位数字取件码。",
        "标签示例：写着 \"7-9-7252\" 的标签，取件码是 7252（前缀 7-9 是货架号，不算取件码）。",
        "请按从上到下、从左到右的顺序，列出你看到的每一个 4 位数字，用英文逗号分隔。",
        "只输出数字本身，不要任何解释、标点或描述。",
        "如果一个都没有看到，只输出 NONE。",
    ].joined()

    func recognizeCodes(in image: CGImage) async throws -> [CodeCandidate] {
        let cfg = config
        guard !cfg.apiKey.isEmpty else {
            throw RecognitionError.notConfigured("云端识别还没配置 API Key，请到设置里填")
        }
        guard let jpeg = ImageTool.jpegData(image) else {
            throw RecognitionError.badResponse("图片压缩失败")
        }
        let dataURL = "data:image/jpeg;base64," + jpeg.base64EncodedString()

        let body: [String: Any]
        let path: String
        var headers: [String: String] = ["Authorization": "Bearer \(cfg.apiKey)"]
        if cfg.model.hasPrefix("sk-cp") {
            // coding_plan 端点（Coding Plan Key）
            path = "/v1/coding_plan/vlm"
            headers["MM-API-Source"] = "Minimax-MCP"
            body = ["prompt": Self.prompt, "image_url": dataURL]
        } else {
            // minimax / openai_compat：OpenAI 兼容格式
            path = "/v1/chat/completions"
            let textPart: [String: Any] = ["type": "text", "text": Self.prompt]
            let imagePart: [String: Any] = [
                "type": "image_url",
                "image_url": ["url": dataURL],
            ]
            body = [
                "model": cfg.model,
                "messages": [[
                    "role": "user",
                    "content": cfg.imageFirst ? [imagePart, textPart] : [textPart, imagePart],
                ]],
                "max_tokens": 400,
                "temperature": 0.1,
            ]
        }

        let urlStr = cfg.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path
        guard let url = URL(string: urlStr), url.scheme == "https" || url.scheme == "http" else {
            throw RecognitionError.notConfigured("识别地址不合法：\(urlStr)")
        }
        var req = URLRequest(url: url, timeoutInterval: cfg.timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw RecognitionError.badResponse("没有 HTTP 响应")
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        guard (200..<300).contains(http.statusCode) else {
            throw RecognitionError.http(http.statusCode, Self.redact(String(text.prefix(300))))
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RecognitionError.badResponse(Self.redact(String(text.prefix(300))))
        }
        if let base = obj["base_resp"] as? [String: Any],
           let code = base["status_code"] as? Int, code != 0 {
            let msg = (base["status_msg"] as? String) ?? ""
            throw RecognitionError.upstream("模型错误 \(code): " + Self.redact(msg))
        }
        if let err = obj["error"] {
            throw RecognitionError.upstream("模型返回错误: " + Self.redact(String(String(describing: err).prefix(300))))
        }
        let content = Self.normalizeContent(obj)
        // 云端模型只回文字，没有坐标；命中照片画框走 locateCode 全帧兜底。
        return Matcher.extractCodes(content).map { CodeCandidate(code: $0, box: nil) }
    }

    /// content 可能是字符串，也可能是 [{type:'text',text:'2790'}] 数组。
    /// 不能直接 String(out)：数组会变成 "[object Object]"，抽码永远空。
    static func normalizeContent(_ obj: [String: Any]) -> String {
        if let choices = obj["choices"] as? [[String: Any]],
           let msg = choices.first?["message"] as? [String: Any] {
            return flattenContent(msg["content"])
        }
        if obj["content"] != nil {
            return flattenContent(obj["content"])
        }
        return ""
    }

    private static func flattenContent(_ content: Any?) -> String {
        if let s = content as? String { return s }
        if let arr = content as? [[String: Any]] {
            let joined = arr.compactMap { $0["text"] as? String }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined
        }
        return ""
    }

    /// 去掉可能出现在错误信息里的密钥（和原版 redact 同口径，宁可多打码也不要漏）。
    static func redact(_ s: String) -> String {
        var out = s
        let patterns: [(String, String)] = [
            ("sk-[A-Za-z0-9._-]{6,}", "sk-***"),
            ("(Bearer\\s+)[^\"',\\s}]+", "$1***"),
            ("eyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}(?:\\.[A-Za-z0-9_-]*)?", "***"),
            ("((?:api[\\s_-]*key|secret[\\s_-]*key|access[\\s_-]*token|authorization)\"?\\s*[:=]\\s*\"?(?:Bearer\\s+)?)[^\"',\\s}]+", "$1***"),
            ("((?:^|[\\s\"'({,])key\\s*[:=]\\s*\"?)[^\"',\\s}]+", "$1***"),
            ("((?:^|[\\s\"'({,])token\\s*[:=]\\s*\"?)[^\"',\\s}]+", "$1***"),
            ("((?:^|[\\s\"'({,])secret\\s*[:=]\\s*\"?)[^\"',\\s}]+", "$1***"),
        ]
        for (pattern, template) in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            out = re.stringByReplacingMatches(
                in: out,
                range: NSRange(location: 0, length: (out as NSString).length),
                withTemplate: template
            )
        }
        return out
    }
}

// MARK: - 引擎工厂

enum RecognitionEngineFactory {
    @MainActor
    static func make(settings: SettingsStore) -> RecognitionEngine {
        switch settings.engineMode {
        case .onDevice:
            return VisionRecognitionEngine()
        case .cloud:
            return CloudRecognitionEngine(config: .init(
                baseURL: settings.cloudBaseURL,
                apiKey: settings.cloudAPIKey,
                model: settings.cloudModel,
                imageFirst: settings.cloudImageFirst
            ))
        }
    }

    /// 引擎配置指纹：设置变了才需要重建引擎。
    ///
    /// 以前扫描主循环每帧都 make 一次引擎——本机引擎无所谓，
    /// 云端引擎却是每帧重建一份配置对象。
    @MainActor
    static func signature(for settings: SettingsStore) -> String {
        switch settings.engineMode {
        case .onDevice:
            return "onDevice"
        case .cloud:
            return "cloud|\(settings.cloudBaseURL)|\(settings.cloudAPIKey)|\(settings.cloudModel)|\(settings.cloudImageFirst)"
        }
    }
}

/// 识别引擎缓存：配置指纹没变就复用同一个引擎，不每帧新建。
@MainActor
final class RecognitionEngineCache {
    private var engine: RecognitionEngine?
    private var signature = ""
    /// 累计重建次数。测试用它守住「设置没变就不重建」这条。
    private(set) var buildCount = 0

    func engine(for settings: SettingsStore) -> RecognitionEngine {
        let sig = RecognitionEngineFactory.signature(for: settings)
        if let cached = engine, signature == sig {
            return cached
        }
        let made = RecognitionEngineFactory.make(settings: settings)
        engine = made
        signature = sig
        buildCount += 1
        return made
    }
}
