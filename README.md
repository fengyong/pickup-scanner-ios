# 找快递（iOS 原生版）

站在快递站，对着堆积的包裹说一句话（或输一个码），手机自动定时拍照识别，找到你的件就震动 + 语音播报。

> 原版是微信小程序 [pickup-scanner](/Users/ola/drax-toolbox/pickup-scanner)；本工程是 iOS 原生重制版，
> 核心防误报语义（抽码规则 / 形近折叠 / 多帧投票 / 语音指令守卫）逐条移植并有单元测试钉住。
> UI 按 iOS 原生产品质感重新设计（全屏取景 + 玻璃拟态控件 + Tab 结构）。

---

## 怎么跑

```bash
# 生成工程（改 project.yml 后需要重新生成）
xcodegen generate

# 打开
open MiPickupScanner.xcodeproj
```

Xcode 里选模拟器或真机直接 Run。需要 iOS 17+。

**真机才有的能力**：相机取景与拍摄、真实识别链路。模拟器里相机是占位图，
但识别引擎可以用单元测试里的真实照片走完。

## 测试

```bash
# 单元测试（算法移植对齐 + Vision 引擎真实照片召回）
xcodebuild -project MiPickupScanner.xcodeproj -scheme MiPickupScanner \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -only-testing:MiPickupScannerTests test

# UI 走查（截图到 /tmp/pickup-shots/）
xcodebuild -project MiPickupScanner.xcodeproj -scheme MiPickupScanner \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -only-testing:MiPickupScannerUITests test
```

---

## 和原版的对应关系

| 原版（小程序） | 本工程（iOS） | 说明 |
|---|---|---|
| `utils/matcher.js` | `Core/Matcher.swift` | 抽码规则 0（打码手机号抹除）、形近折叠、匹配分级、投票器，语义逐条一致 |
| `utils/speech.js` 解析部分 | `Core/SpeechParser.swift` | 中文数字、指令分类、广播称呼语守卫、否定句 |
| `pages/scan/index.js` 扫描循环 | `Scan/ScanViewModel.swift` | 飞行帧保护、失败退避、15s 提醒冷却、换码清零补丁 |
| `cloudfunctions/ocr` 视觉识别 | `Services/RecognitionEngine.swift` | 双引擎，见下 |
| WechatSI 同声传译插件 | `Services/SpeechService.swift` | SFSpeechRecognizer 按住说话 + AVSpeechSynthesizer 播报 |
| WXML/WXSS 界面 | SwiftUI | 重新设计，见「设计」 |

### 识别引擎（双引擎）

1. **本机识别（默认）**：Apple Vision 多尺度切块（整帧 + 2×2/3×3/4×4 放大），
   逐行抽码取并集。免费、离线、不出图。
2. **云端识别**：MiniMax / OpenAI 兼容视觉模型（设置里填 Base URL / Key / 模型），
   请求格式、PROMPT、错误脱敏与原版云函数一致。

真实照片实测（`fixtures/pile.jpg`，9 个真值取件码）：

| 路径 | 召回 |
|---|---|
| 整帧一次 | 5/9 |
| 单路切块 | 6~8/9 |
| 多尺度并集（桌面 macOS） | 8/9 |
| 多尺度并集（iOS 模拟器） | 7/9（漏 4547、6963，全图最小最歪的两个标签） |
| 原版 MiniMax VLM（对照） | 9~10/10 |

误报由「完全一致才命中 + 5 帧投票（形近要 4/5）」过滤；漏报方向可接受（换角度重扫）。

---

## 目录

```
mi-pickup-scanner/
├── project.yml                     xcodegen 工程定义
├── MiPickupScanner/
│   ├── App/                        入口 + AppModel 装配
│   ├── Core/
│   │   ├── Matcher.swift           抽码 / 匹配 / 多帧投票（移植 matcher.js）
│   │   ├── SpeechParser.swift      中文数字 / 指令解析（移植 speech.js）
│   │   └── Constants.swift         投票门槛（5 帧 / 3 票 / 形近 4 票）
│   ├── Services/
│   │   ├── CameraService.swift     AVCaptureSession + 帧抓取
│   │   ├── RecognitionEngine.swift Vision 多尺度引擎 + 云端 VLM 引擎
│   │   ├── SpeechService.swift     按住说话 + 播报
│   │   ├── HistoryStore.swift      命中记录（JSON + 缩略图）
│   │   ├── SettingsStore.swift     设置 / 目标码持久化
│   │   └── HapticsService.swift    命中触觉
│   ├── Scan/                       扫描 Tab（视图 + 主循环编排）
│   ├── History/                    记录 Tab
│   ├── Settings/                   设置页
│   └── DesignSystem/Theme.swift    颜色 / 字体 / 玻璃卡片
├── MiPickupScannerTests/           单元测试（含真实照片召回验收）
└── MiPickupScannerUITests/         UI 截图走查
```

## 设计

- 全屏相机取景，顶栏「目标码胶囊 + 间隔菜单 + 设置」，底栏「状态/投票进度 + 本轮码 chips + 控制簇」
- 取件码一律 SF Rounded 等宽数字；形近候选（如 `279O`）用橙色和精确码区分
- 命中横幅：大码 + 完全匹配/形近匹配分级 + 照片已存相册；触觉（短震+长震）+ 语音播报三通道
- 录音浮层实时转写，「松开执行 · 上滑取消」
- 记录页：缩略图 + 码 + 匹配等级 + 时间，点按复制，滑动删除；空态用 ContentUnavailableView
- 语音指令与原版同口径：换码必须说「查询 + 码」，广播称呼语拒收，「不要停」不触发停止

界面验收截图在 [`docs/shots/`](docs/shots/)：

| 文件 | 界面 |
|---|---|
| `01-scan-hit.png` | 命中横幅（找到了 / 2790） |
| `02-history.png` | 记录列表 |
| `03-settings.png` | 设置（识别引擎切换） |
| `04-manual-input.png` | 手动输入兜底 |
| `05-scan-idle.png` | 待命态 |
| `06-history-empty.png` | 记录空态 |

## 已知边界

- 模拟器无相机：扫描页显示占位图，识别链路由单元测试（真实照片）覆盖
- Apple Vision 在部分极小/严重倾斜标签上会漏（实测漏 4547、6963）；可切云端引擎兜底
- 语音识别需真机验证（模拟器 SFSpeechRecognizer 行为不完全一致）
