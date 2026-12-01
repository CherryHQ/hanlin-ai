# 翰林院 2.0 规划

> 版本：草案 v1（2026-11-23）
> 分支：`develop`
> 范围：只做 iOS / iPadOS 原生 Agent 应用，不做服务端
> 说明：文中代码都是**示意代码，没有编译过**，用来说明结构和关键接口。外部资料的路径以各仓库当时的版本为准。

---

## 目录

0. [定位与原则](#0-定位与原则)
1. [十个招牌功能](#1-十个招牌功能)
2. [总体架构](#2-总体架构)
3. [主题一：减少依赖，深度自研](#3-主题一减少依赖深度自研)
4. [主题二：深度适配 iOS / iPadOS](#4-主题二深度适配-ios--ipados)
5. [主题三：原生 iOS Agent 内核](#5-主题三原生-ios-agent-内核)
6. [主题四：新模型与新应用范式](#6-主题四新模型与新应用范式)
7. [现有功能升级对照表](#7-现有功能升级对照表)
8. [数据、迁移与合规](#8-数据迁移与合规)
9. [路线图与任务拆分](#9-路线图与任务拆分)
10. [测试与质量](#10-测试与质量)
11. [风险与待确认事项](#11-风险与待确认事项)
12. [参考索引](#12-参考索引)
13. [决策记录](#13-决策记录)

---

## 0. 定位与原则

**定位：装在口袋里的私人 Agent。** 数据只放在设备和用户自己的 iCloud 里，不经过任何翰林服务器。模型用用户自带的 Key，也可以用端侧模型。翰林能看懂用户的日程、健康、照片、文件和知识库，能在手机上算数据、写文档、查网页，最后把结果交到用户手里。

| 主题 | 原则 |
|---|---|
| 减少依赖，深度自研 | 只保留“引擎级”的外部依赖（llama.cpp、Pyodide），其余自己写 |
| 深度适配 iOS | 系统框架优先：能用 Apple 框架做的，就不引入第三方 |
| 原生 iOS Agent | Agent 不只活在聊天框里，系统的每个入口都能派任务、看进度、做审批 |
| 新模型与新范式 | 走原生协议，回传推理产物，模型目录远程更新，新模型不发版也能用上 |

**系统版本：** 部署目标为 iOS / iPadOS 18.0，用最新的 SDK（iOS 27）编译。iOS 26 和 27 的新能力用 `#available` 分层启用。

**现状基线（develop @ d993c19）：**
- 约 3.95 万行 Swift。最大的三个文件是 `ChatViewComponents.swift`（5513 行）、`APIManager.swift`（4254 行）、`ChatViewBottom.swift`（2379 行）。
- 13 个 SPM 依赖。
- 请求链路只实现了 OpenAI Chat Completions；推理内容只读取，不回传。
- 代码执行依赖 emkc.org 的公共 Piston 服务，该服务从 2026-02-15 起改为白名单制，现在返回 401。
- 工程虽然勾选了 iPad，但没有 `NavigationSplitView`；App Intents 只有一个 `OpenVisionIntent`。
- develop 新增的 `Services/AICore/` 是骨架，还没有接入调用链；`MarkdownLaTeXView` 已经接入。

---

## 1. 十个招牌功能

| # | 功能 | 一句话 | 主要技术 |
|---|---|---|---|
| 1 | 离线翰林 | 飞行模式下也能聊天、查知识库、做总结 | Foundation Models、llama.cpp、`NLContextualEmbedding`、SpeechAnalyzer、Translation |
| 2 | 口袋计算机 | 在本地运行 Python / JS / SQLite，工作区在“文件”App 里可见，结果用原生图表展示 | Pyodide（WKWebView）、JavaScriptCore、libsqlite3、Swift Charts |
| 3 | 用快捷指令做定时任务 | 不需要服务器，也能“每天 8 点出晨报” | App Intents，配合快捷指令的个人自动化 |
| 4 | 系统级入口 | 从分享菜单派任务，在 Spotlight 里搜成果物，用灵动岛看进度，在锁屏上直接审批 | 分享扩展、`IndexedEntity`、ActivityKit、通知动作、控制中心控件 |
| 5 | 个人上下文引擎 | 日历、健康、照片、通讯录、记忆、知识库统一检索，所有数据访问都能在面板里查看 | EventKit、HealthKit、PhotoKit、Contacts，以及“个人数据面板” |
| 6 | 可见的浏览器 Agent | Agent 在一个看得见的网页窗口里浏览和提取内容，用户随时可以接管 | WKWebView 加注入的 JS 桥 |
| 7 | iPad 工作台 | 三栏布局、多窗口、拖放、键盘、菜单栏、Pencil，左边对话、右边成果物 | `NavigationSplitView`、多场景（scene）、`.commands` |
| 8 | 任意模型，原生协议 | 20 多家供应商、Coding Plan、Apple 端侧模型和 PCC 模型 | HLModels |
| 9 | 手机上装 Skills 和 MCP | 从“文件”、链接或 GitHub 导入技能；远程 MCP 支持 OAuth 登录 | HLAgent、`ASWebAuthenticationSession` |
| 10 | 实时视觉和语音 | 摄像头边看边聊；离线语音识别和朗读 | 实时 WebSocket、视觉智能、SpeechAnalyzer |

---

## 2. 总体架构

### 2.1 工程结构

在仓库里放**一个本地 SPM 包、多个 target**。依赖方向由 target 强制约束，不允许出现循环依赖。所有类型都是真正独立的类型，**不用 extension 切片的方式拆分大文件**。

```
AI_HLY/                          现有 App 源码，逐步瘦身，最后只剩界面和组装代码
Packages/HanlinKit/
  Package.swift
  Sources/
    HLFoundation/                SSE、JSONValue、Keychain、日志、并发工具
    HLModels/                    协议实现、供应商、compat、模型目录、推理产物
    HLAgent/                     Agent 循环、会话树、压缩、审批、子 Agent、Skills、MCP
    HLRuntime/                   工作区、JS、Pyodide、SQLite、浏览器
    HLTools/                     系统工具与内置工具
    HLLocal/                     Foundation Models、llama.cpp、本地向量、语音
    HLText/                      文本引擎（模型 / 排版 / 编辑器）
      HLTextModel/  HLTextKit/  HLEditor/
    HLMath/                      TeX 子集解析与 OpenType MATH 排版
    HLDocuments/                 ZIP、OOXML、PDF、HTML 的读写
  Tests/                         每个 target 一组测试，fixtures 放在 Tests/Resources
Extensions/
  ShareExtension/                分享扩展
  HanlinWidgets/                 小组件、控制中心控件、实时活动
docs/
```

### 2.2 依赖关系

```
HLFoundation ◀── HLModels ◀── HLAgent ◀── App
      ▲              ▲            ▲
      │              │            ├── HLTools ──┐
      │              │            ├── HLRuntime ├─▶ HLDocuments
      │              └── HLLocal ─┘             │
      └── HLMath ◀── HLText ◀────────────────────┘
```

规则：
- HLModels 不认识 SwiftData，也不认识 UI。
- HLAgent 通过协议使用持久化，具体的 SwiftData 实现放在 App 层。
- 扩展（分享扩展、小组件）只依赖 HLFoundation 和一层很薄的“任务投递”接口，避免把整个 Agent 打进扩展进程。

### 2.3 Package.swift（示意）

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HanlinKit",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "HanlinKit", targets: ["HLAgent", "HLText", "HLLocal", "HLRuntime", "HLTools"]),
        .library(name: "HLFoundation", targets: ["HLFoundation"]),
    ],
    targets: [
        .target(name: "HLFoundation"),
        .target(name: "HLModels", dependencies: ["HLFoundation"]),
        .target(name: "HLDocuments", dependencies: ["HLFoundation"]),
        .target(name: "HLMath", dependencies: ["HLFoundation"], resources: [.copy("Fonts")]),
        .target(name: "HLTextModel", dependencies: ["HLFoundation"], path: "Sources/HLText/HLTextModel"),
        .target(name: "HLTextKit", dependencies: ["HLTextModel", "HLMath"], path: "Sources/HLText/HLTextKit"),
        .target(name: "HLEditor", dependencies: ["HLTextKit"], path: "Sources/HLText/HLEditor"),
        .target(name: "HLRuntime", dependencies: ["HLFoundation", "HLDocuments"], resources: [.copy("Pyodide")]),
        .target(name: "HLLocal", dependencies: ["HLModels", "llama"]),
        .target(name: "HLTools", dependencies: ["HLFoundation"]),
        .target(name: "HLAgent", dependencies: ["HLModels", "HLRuntime", "HLTools"]),
        .binaryTarget(name: "llama", path: "Binaries/llama.xcframework"),
        .testTarget(name: "HLModelsTests", dependencies: ["HLModels"], resources: [.copy("Fixtures")]),
        // ...
    ]
)
```

---

## 3. 主题一：减少依赖，深度自研

### 3.1 依赖去向

| 现有依赖 | 替代方案 | 什么时候删 |
|---|---|---|
| RichTextKit | 不需要替代（目前只声明了 `RichTextContext`，没有实际使用，见 `ChatViewComponents.swift:115`） | M0 |
| MarkdownUI、swift-cmark、NetworkImage | HLText（只读模式） | M1 |
| LaTeXSwiftUI、MathJaxSwift、SwiftDraw | HLMath | M5（在此之前用作公式兜底） |
| SwiftSoup、swift-html-entities | HLDocuments.HTML（自研分词器和正文提取）；动态页面直接取 WKWebView 的 DOM | M3 |
| ZIPFoundation、CoreXLSX、XMLCoder | HLDocuments.ZIP 和 HLDocuments.OOXML | M3 |
| LLM.swift | HLLocal.Llama：在 llama.cpp 官方 XCFramework 上自己封装一层 | M5 |

**最终保留的外部组件：** llama.cpp（二进制 XCFramework）和 Pyodide（作为资源打包进 App）。

### 3.2 HLText：统一的文本引擎

一套引擎，两种模式：
- `HLTextView`：只读，支持流式输出，用在聊天里。
- `HLEditorView`：所见即所得编辑器，用在知识库、写作和成果物里。

整体结构：

```
Markdown 字符串 ⇄ 文档语法树（块/行内节点，带稳定 ID）⇄ TextKit 2 视图
    存储、同步、发给模型           编辑操作作用在这里              只负责显示和输入
```

#### 3.2.1 HLTextModel：语法树、解析、序列化、编辑操作

```swift
public struct NodeID: Hashable, Sendable { let raw: UInt64 }

public indirect enum Block: Sendable {
    case paragraph(NodeID, [Inline])
    case heading(NodeID, level: Int, [Inline])
    case codeBlock(NodeID, language: String?, code: String)
    case mathBlock(NodeID, tex: String)
    case quote(NodeID, [Block])
    case list(NodeID, ordered: Bool, start: Int, tight: Bool, items: [ListItem])
    case table(NodeID, Table)
    case thematicBreak(NodeID)
    case html(NodeID, String)
    // 翰林扩展：成果物卡片、工具调用卡片、审批卡片、思考过程、图表
    case custom(NodeID, kind: String, payload: JSONValue)
}

public indirect enum Inline: Sendable {
    case text(String), code(String), math(String)
    case emphasis([Inline]), strong([Inline]), strike([Inline])
    case link(url: String, title: String?, [Inline])
    case image(url: String, alt: String)
    case citation(index: Int, sourceID: String)
    case softBreak, hardBreak
}

public struct Document: Sendable {
    public var blocks: [Block]
    public var version: Int
}
```

**增量解析（流式输出的关键）**：

```swift
public struct IncrementalParser {
    private(set) var frozen: [Block] = []      // 已经闭合的块，之后不再改动
    private var tailSource = Substring()        // 最后一个未闭合块的源码

    /// 流式追加文本。只重新解析尾部，所以耗时与全文长度无关。
    public mutating func append(_ delta: String) -> ParseUpdate {
        tailSource += delta
        let (closed, openTail) = BlockScanner.scan(tailSource)   // 按块切分
        frozen.append(contentsOf: closed.map(BlockParser.parse))
        tailSource = openTail
        return ParseUpdate(appended: closed.count, provisionalTail: BlockParser.parseProvisional(openTail))
    }
}
```

- 块级切分按 CommonMark 规范的两阶段算法：先确定块结构，再解析行内内容。
- **未闭合的结构临时补全**：例如未闭合的代码围栏当作已闭合渲染，未闭合的 `**` 当作普通文本，避免画面闪烁。
- 序列化器保证 `parse(serialize(doc)) == doc`（对可规范化的结构），并用属性测试覆盖。

**编辑操作**（借鉴 ProseMirror 的 transform）：

```swift
public enum Step: Sendable {
    case replaceText(node: NodeID, range: Range<Int>, with: String)
    case setMark(node: NodeID, range: Range<Int>, mark: Mark, on: Bool)
    case insertBlock(after: NodeID?, Block)
    case removeBlock(NodeID)
    case moveBlock(NodeID, after: NodeID?)
    case setBlockType(NodeID, BlockType)
}

public struct Transaction: Sendable {
    public var steps: [Step]
    public var origin: Origin           // .user / .agent(runID) / .undo
    public func inverted(against doc: Document) -> Transaction { ... }
}
```

- 用户输入、撤销重做、Agent 改文档都表示成 `Transaction`。
- Agent 改文档时会生成一组 `Transaction`，界面把它们显示成差异，用户可以逐条接受或拒绝。
- **只支持 Markdown 能表达的样式**（不做字体颜色、字号），确保存回 Markdown 时不走样。

#### 3.2.2 HLTextKit：TextKit 2 排版

- `NSTextContentStorage` 存放由语法树生成的 `NSAttributedString`。每一段都带一个自定义属性 `.hlNodeID`，用来从屏幕位置反查对应的节点。
- 用 `NSTextLayoutManagerDelegate` 为不同的块返回自定义的 `NSTextLayoutFragment` 子类：

```swift
final class CodeBlockFragment: NSTextLayoutFragment {
    override func draw(at point: CGPoint, in context: CGContext) {
        drawRoundedBackground(context)       // 圆角背景
        super.draw(at: point, in: context)   // 已着色的代码文本
    }
    override var renderingSurfaceBounds: CGRect { /* 扩出内边距 */ }
}
// 同样的方式还有：QuoteFragment、MathBlockFragment、TableFragment、CardFragment
```

- **行内公式和图片**：用 `NSTextAttachment` 配合 `NSTextAttachmentViewProvider`，按基线对齐。
- **表格**：iOS 的 TextKit 没有 `NSTextTable`（只有 macOS 有）。方案是 `TableFragment` 自己绘制网格。表格太宽时，退化为嵌入一个可以横向滚动的视图（用 attachment view provider 实现）。
- **代码高亮**：自研的分词器，先覆盖 20 种常用语言，规则用 TextMate 风格的正则子集，主题跟随系统的深浅色模式。

#### 3.2.3 HLEditor：对外组件

```swift
public struct HLTextView: UIViewRepresentable {        // 聊天用：只读 + 流式
    public init(markdown: String, streaming: Bool, style: HLTextStyle = .chat)
}
public struct HLEditorView: UIViewRepresentable {      // 写作用：所见即所得
    public init(document: Binding<Document>, mode: EditorMode = .rich)   // .rich / .source
}
```

- **Markdown 快捷输入**：行首输入 `# `、`- `、`1. `、`> `、```` ``` ````、`$$` 时，自动转换成对应的块。
- 支持 Writing Tools：`UITextView` 的 `writingToolsBehavior` 设为 `.complete`，并处理 Writing Tools 改写后的结果写回语法树。
- **公式编辑**：点击公式弹出 LaTeX 源码框并实时预览；不做结构化的公式编辑器。
- **聊天长列表**：每条消息用一个轻量的只读实例，在列表里复用；不要把整段对话放进一个巨大的文本视图。
- **导出**：PDF（`UIGraphicsPDFRenderer` 配合同一套布局）、长图、HTML，以及通过 HLDocuments 导出 DOCX。

**参考**：develop 的 `AI_HLY/Views/Components/MarkdownLaTeXView.swift`（块切分 :118、行内解析 :338、流式布局 :582-745）可以作为过渡方案，它的块切分逻辑可以迁移进 HLTextModel。

### 3.3 HLMath：原生公式排版

处理流程：

```
TeX 字符串 → 词法分析 → 语法分析（KaTeX 支持的子集）→ MathList → 排版（按 TeX 附录 G 的规则 + OpenType MATH 常量）→ MathDisplay（字形、位置）→ CoreText 绘制
```

- **字体**：内置 Latin Modern Math（GUST 字体许可证）。所有排版参数都从字体的 OpenType MATH 表里读取，包括上下标偏移、分数线粗细、根号间距、可伸缩的定界符组合等。
- **分期实现**：
  - 第一期：上下标、分式、根号、`\sum`/`\int`/`\lim` 等大型运算符、矩阵（`pmatrix`/`bmatrix`）、希腊字母和常用符号、`\text`、`\left`/`\right`。
  - 第二期：`align`/`cases`、`\overbrace`、`\underbrace`、颜色、化学式（`\ce` 子集）。
- **兜底**：遇到无法解析的公式，显示带样式的 TeX 源码，并在后台记录下来，作为补充语法的依据。

```swift
public struct MathRenderer {
    public static func layout(_ tex: String, font: MathFont, size: CGFloat, style: MathStyle) throws -> MathDisplay
}
public final class MathDisplay {
    public let width: CGFloat, ascent: CGFloat, descent: CGFloat
    public func draw(in ctx: CGContext, at origin: CGPoint)
}
```

### 3.4 HLDocuments：文件读写

**ZIP 读取**：基于 Compression 框架。`COMPRESSION_ZLIB` 对应的就是原始 DEFLATE 格式，正好是 ZIP 里用的格式。

```swift
public struct ZipReader {
    public init(url: URL) throws            // 读取 End of Central Directory，再读中央目录
    public var entries: [ZipEntry] { get }
    public func data(for entry: ZipEntry) throws -> Data {
        // 从本地文件头之后读取压缩数据：
        // method 0 = stored，直接返回；method 8 = deflate，交给 compression_decode_buffer
        // 用 CRC32 校验；ZIP64 在第二期支持
    }
}
public struct ZipWriter { /* 写 DOCX / XLSX 时用：stored 或 deflate，并写入中央目录 */ }
```

- **OOXML**：用 `XMLParser`（SAX 方式）读取 DOCX 的 `word/document.xml`、XLSX 的 `sharedStrings.xml` 和 `sheetN.xml`、PPTX 的 `ppt/slides/slideN.xml`。写入时用模板骨架加字符串拼接。
- **HTML**：
  - 实现 WHATWG 分词规则的一个子集，加上实体解码。
  - 正文提取按 Readability 的思路：根据文本密度、链接密度、标签权重打分。
  - 需要 JS 渲染的页面，交给浏览器 Agent 处理。
- **PDF**：沿用 PDFKit。扫描件用 Vision 的 OCR（iOS 26 上用 `RecognizeDocumentsRequest` 识别出结构化结果）。

**迁移来源**：`AI_HLY/Services/ChatServices/FileContentExtraction.swift`（XLSX :57、PPTX :89、统一入口 :140），以及 `AI_HLY/Services/ChatServices/WebReadTool.swift`（正文提取 :88）。

---

## 4. 主题二：深度适配 iOS / iPadOS

### 4.1 能力分层

| | iOS 18（基础） | iOS 26（增强） | iOS 27（增强） |
|---|---|---|---|
| 入口 | App Intents、App Shortcuts、分享扩展、`IndexedEntity` 接入 Spotlight、控制中心控件（`ControlWidget`）、小组件、操作按钮 | 交互式 Snippet（`SnippetIntent`）、视觉智能（`IntentValueQuery` + `SemanticContentDescriptor`） | `LongRunningIntent`、`SyncableEntity`、`IndexedEntityQuery`；Siri AI 的 `ToolIntent` 只在内测包里验证 |
| 长任务 | 实时活动、可交互通知、`beginBackgroundTask`、充电时用 `BGProcessingTask` 建索引 | `BGContinuedProcessingTask` | `LongRunningIntent` |
| 端侧智能 | `NLContextualEmbedding`、Translation 框架、Vision OCR、`ImageCreator`（18.4） | Foundation Models、SpeechAnalyzer、`RecognizeDocumentsRequest` | `LanguageModel` 协议、PCC 模型、端侧模型的多模态输入 |
| 界面 | `NavigationSplitView`、多场景、拖放、键盘、指针 | Liquid Glass、iPadOS 菜单栏、新的窗口系统 | 用 iOS 27 SDK 编译后，`UIDesignRequiresCompatibility` 失效，Liquid Glass 必须适配完成 |

### 4.2 App Intents（入口层）

```swift
struct AskHanlinIntent: AppIntent {
    static let title: LocalizedStringResource = "问翰林"
    static let openAppWhenRun = false
    @Parameter(title: "问题") var prompt: String
    @Parameter(title: "技能") var skill: SkillEntity?
    @Parameter(title: "附件") var files: [IntentFile]?

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let run = try await RunLauncher.shared.start(prompt: prompt, skill: skill?.id, files: files ?? [], origin: .intent)
        let result = try await run.awaitCompletion(timeout: .seconds(25))   // 一般 Intent 有 30 秒左右的限制
        return .result(value: result.summary, dialog: "\(result.summary)")
    }
}

@available(iOS 27.0, *)
extension AskHanlinIntent: LongRunningIntent { /* 定期上报进度，突破 30 秒的限制 */ }

struct ArtifactEntity: IndexedEntity {           // 成果物进入 Spotlight
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "成果物"
    var id: UUID
    @Property(title: "标题") var title: String
    var displayRepresentation: DisplayRepresentation { .init(title: "\(title)") }
    static let defaultQuery = ArtifactQuery()
}

struct HanlinShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskHanlinIntent(), phrases: ["用 \(.applicationName) 问一下"], shortTitle: "问翰林", systemImageName: "sparkles")
        AppShortcut(intent: RunSkillIntent(), phrases: ["用 \(.applicationName) 运行技能"], shortTitle: "运行技能", systemImageName: "wand.and.stars")
        AppShortcut(intent: DailyBriefIntent(), phrases: ["\(.applicationName) 晨报"], shortTitle: "晨报", systemImageName: "sun.max")
    }
}
```

**没有服务器时的定时任务**：在 App 里提供“添加到快捷指令自动化”的引导（深链接到快捷指令 App，并附图文说明）。用户在快捷指令里按时间、地点、连接充电器、开关专注模式等条件运行 `DailyBriefIntent` 或 `RunSkillIntent`。这个方案依赖用户手动配置，要在界面上讲清楚。

**现有代码**：`AI_HLY/VisionIntent.swift:12`（`OpenVisionIntent`），会迁到新的 `Intents/` 目录下。

### 4.3 长任务和进度

```swift
enum BackgroundRunner {
    static func continueInBackground(_ run: AgentRun) {
        if #available(iOS 26.0, *) {
            let req = BGContinuedProcessingTaskRequest(identifier: "com.hanlin.run.\(run.id)", title: run.title, subtitle: "翰林正在处理")
            req.strategy = .fail                        // 系统资源不足时直接失败，不排队
            try? BGTaskScheduler.shared.submit(req)     // 必须在用户操作后、App 处于前台时提交
            // 在 handler 里：run.progress 持续更新 task.progress；到期时 run.checkpoint()
        } else {
            let id = UIApplication.shared.beginBackgroundTask(withName: run.title) { run.checkpoint() }
            Task { await run.awaitCompletionOrCheckpoint(); UIApplication.shared.endBackgroundTask(id) }
        }
        RunActivity.start(for: run)   // 实时活动和灵动岛（iOS 16.1+）
    }
}
```

- **断点续跑**：每完成一步就保存一个检查点。被系统终止后，下次打开 App 会提示“继续任务”。
- **审批**：通过可交互通知（`UNNotificationAction`）在锁屏上直接批准或拒绝；灵动岛上也有按钮（用 `Button(intent:)` 配合 `LiveActivityIntent`）。

### 4.4 系统能力做成工具

| 工具 | 框架 | 权限 | 结果能否同步 |
|---|---|---|---|
| 日历、提醒事项 | EventKit | 完全访问 / 仅写入 | 可以 |
| 健康 | HealthKit | 按类型授权 | **只存本机**（审核指南 5.1.3） |
| 照片搜索 | PhotoKit + Vision | 有限访问或完全访问 | 只同步元数据 |
| 通讯录 | Contacts | 有限访问 | 可以 |
| 位置、地图、路线 | CoreLocation、MapKit | 使用期间 | 可以 |
| 天气 | WeatherKit | entitlement | 可以 |
| 家庭 | HomeKit | 授权 | 可以 |
| 邮件、短信 | MessageUI | 每次由用户确认发送 | 可以 |
| 剪贴板 | UIPasteboard | 系统提示 | 不同步 |
| 金融（可选） | FinanceKit | 需申请 entitlement，有地区限制 | 只存本机 |

**迁移来源**：`HealthServices.swift:5`（`HealthTool`）、`CalendarService.swift:20/222`、`MapServices.swift:14-180`、`WeatherServices.swift:12`。

### 4.5 文件、同步和安全

- **工作区**：放在 `Documents/Workspaces/<runID>/`。Info.plist 里开启 `UIFileSharingEnabled` 和 `LSSupportsOpeningDocumentsInPlace`，这样在“文件”App 的“我的 iPhone > 翰林院”里就能看到。
- **跨设备**：可以选择把工作区放进 iCloud Drive 的 ubiquity 容器，配合 `NSFileCoordinator` 和 `NSMetadataQuery` 使用。
- **API Key**：从 SwiftData 迁到 Keychain，设置 `kSecAttrSynchronizable = true`，随 iCloud 钥匙串同步。
- **锁定**：App 本身和单个会话都可以用面容 ID 锁定（`LAContext`）。
- **接力**：会话和成果物页面发布 `NSUserActivity`，可以在 iPhone 和 iPad 之间接力。

### 4.6 iPad 工作台

- **三栏布局**（`NavigationSplitView`）：会话列表 / 对话 / 成果物和工作区。在紧凑宽度下自动折叠成两栏或单栏。
- **多窗口**：用 `WindowGroup(for: SessionID.self)` 支持多窗口，在台前调度里可以并排打开多个会话。
- **菜单栏和快捷键**：`.commands { CommandMenu("会话") {...} }` 同时提供 iPadOS 26 的菜单栏和键盘快捷键。
- **拖放**：可以把文件、图片、文本拖进对话；成果物也可以拖到其他 App。
- **Apple Pencil**：系统的 Scribble 手写输入；在公式输入框里，手写内容先 OCR 再转成 LaTeX（后续阶段）。

### 4.7 Liquid Glass

- iOS 18 上用标准材质。凡是自定义的 `glassEffect` 等效果，都放在 `if #available(iOS 26, *)` 里。
- 优先使用系统控件，例如工具栏、`TabView`、`sheet`，这些控件会自动获得新的外观。
- 用 iOS 27 SDK 编译后不能再关闭新设计，M4 必须完成全部界面的验收。

### 4.8 腕上翰林（watchOS 手表端 App — AI 卡片范式）

不把手机上的长对话列表搬上手表，而是采用**类似主流 AI 硬件/AI 卡片的腕上微交互范式**，聚焦抬腕即看、抬腕即录、抬腕即批四类高频场景：

| 模块 | 腕上体验 | 核心技术与协同方式 |
|---|---|---|
| 状态监控与锁屏审批 | 实时查看 iPhone 端 Agent 运行进度、当前工具与耗时；遇到工具审批卡片时抬腕直接点击「允许 / 拒绝」或「停止任务」 | `WatchConnectivity`（`updateApplicationContext` / `sendMessage`）、Smart Stack 实时活动镜像、`ApprovalNotificationPayload` |
| 会议录音与重点打点 | 表盘复杂功能或 Apple Watch Ultra 操作按钮一键开始会议录音；录音期间旋转表冠或双击手势打关键时间点（Highlight）；结束录音后自动回传 iPhone 生成转写与结构化会议纪要 | `AVAudioSession`、`AVAudioRecorder`（压缩 AAC/M4A 省电省空间）、`WKExtendedRuntimeSession`、`WCSession.transferFile` 断点续传 + iPhone 端 `HLLocal` / `SpeechAnalyzer` |
| 实时撰写与闪念速记 | 抬腕口述灵感、待办、回复要点或短文，实时流式转文字并生成「闪念 / 待办 / 邮件草稿 / 知识笔记」卡片，同步进 iPhone 知识背包或发起后续 Agent 润色 | 端侧听写 + 轻量化草稿结构，离线先落手表本地队列，连回 iPhone 后经 `PendingShareTaskStore` 同步 |
| 腕上 AI 卡片流 | 将晨报摘要、今日日程提醒、会议纪要卡片、待审批卡片和常用技能快捷入口以纵向卡片流呈现，支持智能叠放（Smart Stack）按时间和事件自动置顶 | `WidgetKit`（表盘复杂功能 + Smart Stack）、`AppIntents`、独立轻量的 `HanlinWatch` Target（仅依赖支持 watchOS 的 `HLFoundation`） |

**架构约束**：
- `HLFoundation` 扩展 `platforms` 支持 `.watchOS(.v11)`，复用任务状态、审批载荷、录音元数据与共享队列协议，避免把大模型推理和 WebKit 运行时打进手表包。
- 离线优先：手表脱离手机时仍可完成会议录音、打点与语音速记；恢复连接后通过 `WatchConnectivity.transferFile` 自动回传 iPhone 处理。

---

## 5. 主题三：原生 iOS Agent 内核

### 5.1 核心概念

| 概念 | 说明 |
|---|---|
| Session | 会话，内部是一棵消息树（每条消息带 `parentId`，可以分支） |
| Run | 一次任务执行：步骤、状态、检查点、所用工作区 |
| Step | 一次模型调用或一次工具调用 |
| Artifact | 成果物：文档、表格、图表、网页、代码、图片，有版本 |
| Workspace | 任务对应的文件目录 |
| Tool | 工具，带权限等级 |
| Skill | 技能，一个包含 `SKILL.md` 的目录 |
| MCPServer | 远程 MCP 服务器配置 |

### 5.2 Agent 循环（借鉴 Pi 的 agent-core）

```swift
public actor AgentLoop {
    public struct Hooks: Sendable {
        var prepareRequest: @Sendable (inout LLMRequest) async -> Void = { _ in }
        var beforeToolCall: @Sendable (ToolCall) async -> ToolDecision = { _ in .allow }   // 审批在这里
        var afterToolCall: @Sendable (ToolCall, inout ToolResult) async -> Void = { _, _ in }
        var finishTurn: @Sendable (AssistantMessage) async -> Void = { _ in }
    }

    private var steerQueue: [UserMessage] = []      // 运行中用户插话
    private var followUpQueue: [UserMessage] = []   // 本轮结束后追加

    public func run(_ run: AgentRun) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                var context = try await run.store.buildContext(leaf: run.leafID)   // 沿会话树取出当前分支
                while !Task.isCancelled {
                    context = try await Compactor.compactIfNeeded(context, model: run.model)
                    var req = LLMRequest(model: run.model, context: context, tools: run.toolset.definitions)
                    await hooks.prepareRequest(&req)
                    let assistant = try await stream(req, into: continuation)       // 转发 LLMEvent
                    try await run.store.append(assistant)
                    guard assistant.stopReason == .toolUse else {
                        if let next = followUpQueue.popFirst() { context.append(next); continue }
                        break
                    }
                    let results = try await executeTools(assistant.toolCalls, run: run, into: continuation)
                    context.append(contentsOf: results)
                    context.append(contentsOf: steerQueue.drain())
                    try await run.checkpoint()
                }
                continuation.finish()
            }
        }
    }
}
```

**工具执行**：
- 只读工具可以并行执行，有副作用的工具串行执行。
- 参数先做 JSON Schema 校验；校验失败时，把错误作为 `isError` 结果回给模型，让它自行修正。
- 工具抛出的异常一律转成错误结果，不中断整个循环。

### 5.3 工具协议和权限

```swift
public enum PermissionLevel: Int, Sendable { case readOnly, confirmOnce, confirmEveryTime }

public protocol AgentTool: Sendable {
    static var name: String { get }
    static var description: String { get }
    static var parameters: JSONSchema { get }
    var permission: PermissionLevel { get }
    var executionMode: ExecutionMode { get }          // .parallel / .serial
    var syncPolicy: SyncPolicy { get }                // .syncable / .localOnly（如健康数据）
    func execute(_ args: JSONValue, context: ToolContext) async throws -> ToolResult
}
```

**现有工具迁移表**：现在 `APIManager.swift:2678-3555` 有 25 个 `case`。

| 现有工具名 | 新位置 | 权限 |
|---|---|---|
| save/retrieve/update_memory | HLAgent.Memory | 写入：确认一次；读取：只读 |
| search_online、search_arxiv_papers | HLTools.WebSearch（优先用厂商自带的搜索） | 只读 |
| read_web_page、extract_remote_file_content | HLTools.WebRead + HLDocuments | 只读 |
| search_knowledge_bag、create_knowledge_document | HLAgent.Knowledge | 只读 / 确认一次 |
| query_location、get_current_location、search_nearby_locations、get_route | HLTools.Maps | 只读 |
| query_weather | HLTools.Weather | 只读 |
| search_calendar_and_reminders、write_system_event | HLTools.Calendar | 只读 / 每次确认 |
| create_web_view、create_canvas、edit_canvas | 并入“成果物” | 确认一次 |
| execute_python_code | HLRuntime.Python（本地运行） | 确认一次 |
| fetch_step/energy/nutrition_details、make_nutrition_data | HLTools.Health | 只读，**只存本机** |

工具的定义和描述现在散落在 `ChatTools.swift:18`（`buildMemoryTools`）等处，要统一改成 `AgentTool` 的静态属性。

### 5.4 会话树、压缩和上下文

- **存储**：每条消息就是一个节点（SwiftData 实体 `HLMessageNode`），字段包括 `id`、`parentID`、`sessionID`、`role`、`contentJSON`、`modelID`、`createdAt`。
- **节点类型**（参考 Pi session-format v3）：`message`、`modelChange`、`thinkingLevelChange`、`compaction`、`branchSummary`、`label`、`custom`。
- **压缩**：
  - 触发条件：`contextTokens > contextWindow − reserveTokens`（默认保留 16k）。
  - 保留最近约 20k token，更早的内容由模型总结成结构化摘要，写成一个 `compaction` 节点并记录 `firstKeptID`。原始节点保留不删。
  - 如果请求因为上下文溢出而失败，自动压缩后重试一次。
- **对话中途的 system 消息**：工具集变化或技能被加载时，追加一条增量的 system 消息，不重写开头的 system 提示词，以免破坏前缀缓存。
- **子 Agent**：调研类任务可以拆给多个子 Run 并行执行，各自有独立的上下文，只把摘要交回主 Run。

### 5.5 HLRuntime：口袋计算机

```swift
public protocol CodeRuntime: Sendable {
    var language: CodeLanguage { get }
    func run(_ code: String, in workspace: Workspace, timeout: Duration) async throws -> RunOutput   // stdout/stderr/文件/图表
}
```

| 运行时 | 实现方式 | 要点 |
|---|---|---|
| JS | JavaScriptCore（`JSContext`） | 只有解释器，适合轻量计算和 MCP code mode；注入 `fs`（限制在工作区内）、`fetch`（需要审批）、`console` |
| Python | Pyodide 跑在一个隐藏的 WKWebView 里 | WebContent 独立进程，有 JIT；超时直接销毁 WebView；numpy、pandas、matplotlib 作为资源预先打包；**运行时不下载任何包** |
| SQL | 系统的 libsqlite3（`import SQLite3`） | 把 CSV 或 XLSX 导入成表，让模型写 SQL 分析 |
| 图表 | Swift Charts | 模型输出 `chart` 块（JSON 格式：mark、x、y、series），由 HLText 原生渲染 |

**Pyodide 的接入方式**：

```swift
final class PyodideRuntime: NSObject, CodeRuntime, WKScriptMessageHandlerWithReply {
    // 1. 用 WKURLSchemeHandler 注册 hlpy:// 协议，从 Bundle 里提供 pyodide.js、.wasm（MIME 类型为 application/wasm）和各个包
    // 2. 加载 hlpy://runtime/index.html，在页面里执行 loadPyodide({ indexURL: "hlpy://runtime/" })
    // 3. 工作区文件通过 JS 桥同步进 Pyodide 的内存文件系统；运行结束后，把新生成的文件写回工作区
    // 4. 调用 evaluateJavaScript("runPython(...)")，等待结果；超时就调 webView.removeFromSuperview() 并重建
    // 5. matplotlib 使用 Agg 后端输出 PNG，作为成果物保存
}
```

- **浏览器 Agent**：一个可见的 WKWebView，使用独立的 `WKWebsiteDataStore.nonPersistent()`，默认不共享用户的登录态。
  - 提供的工具：`open`、`read`（DOM 转 Markdown）、`click`、`fill`、`scroll`、`screenshot`。
  - 每次要提交表单时，都必须先由用户确认。
- **审核边界**：代码对用户可见、可编辑；不下载可执行代码；Skills 只能包含说明文字和解释型脚本（审核指南 2.5.2、2.5.19，开发者协议 3.3.1(B)）。

### 5.6 MCP 客户端

- **传输方式**：只支持 Streamable HTTP（JSON-RPC 2.0，单个 endpoint，用 POST 发送，响应可以是 JSON 或 SSE）。不支持 stdio，因为 iOS 不能启动子进程。
- **认证**：OAuth 2.1 + PKCE，用 `ASWebAuthenticationSession` 完成授权；token 存进 Keychain；支持服务器元数据发现和动态客户端注册（DCR）。
- **工具暴露方式**（参考 Pi 的 mcp.md）：
  - `direct`：直接把工具定义发给模型。
  - `deferred`：默认方式。只告诉模型有这些服务器，模型通过 `tool_search` 按需加载具体工具。
  - `codemode`：模型写一段 JS，在 JavaScriptCore 里调用多个 MCP 工具，再汇总结果。
- **结果截断**：超过 20KB 的结果截掉中间部分，原文作为成果物保存到工作区。
- **实现选择**：可以参考 `modelcontextprotocol/swift-sdk`；按“减少依赖”的原则，建议自己实现客户端子集（initialize、tools/list、tools/call、resources、prompts、通知），大约 1500 行。

```swift
public actor MCPClient {
    public init(endpoint: URL, auth: MCPAuth)
    public func initialize() async throws -> ServerCapabilities
    public func listTools() async throws -> [MCPTool]
    public func callTool(_ name: String, arguments: JSONValue) async throws -> MCPToolResult
}
```

### 5.7 Skills

- **格式**：遵循 agentskills.io 的规范。一个目录对应一个技能，其中 `SKILL.md` 带 YAML 头信息（`name`、`description`），另外可以附带 `scripts/` 和 `references/`。
- **渐进加载**：system 提示词里只列出技能的名称、描述和路径。模型判断需要时，调用 `read_skill` 读取全文；技能里的脚本交给 HLRuntime 执行。
- **导入渠道**：“文件”App、分享扩展、URL（zip 包）、GitHub 仓库路径。
- **安装前安全扫描**：检查可疑的脚本调用、外部网络地址和超大文件，并把检查结果展示给用户。
- **从提示词库迁移**：现有 `PromptRepo` 的条目可以一键转换成 Skill。

### 5.8 记忆与知识库

- **记忆**：从“关键词 + 编辑距离”检索（`APIManager.swift:137-288`）升级为结构化记忆：
  - 每条记忆包含：类别、内容、来源会话、置信度、最后使用时间。
  - 检索方式：本地向量加 BM25 的混合检索。
  - 用户可以查看、编辑、删除每条记忆。
- **知识库**：
  - 向量用 `NLContextualEmbedding` 在本地生成；用户也可以改用云端的 embedding 模型。
  - 检索用 Accelerate（vDSP）暴力计算相似度，十万个切片以内足够快。
  - **向量只存本地，不同步**，在新设备上会重建（目前 `KnowledgeChunk.vectorData` 会通过 CloudKit 同步）。
  - 迁移来源：`Embeddings.swift`（develop）、`APIManager.swift:1940-2143`、`KnowledgeAPI.swift:11`。

---

## 6. 主题四：新模型与新应用范式

### 6.1 HLModels 的三层结构（借鉴 Pi 的 pi-ai）

```
WireProtocol（协议实现）    →  负责请求编码、SSE 解码、推理产物
ProviderConfig（供应商）     →  baseURL、认证方式、compat 差异、请求头
ModelSpec（模型数据）        →  能力、上下文长度、价格、思考档位映射
```

```swift
public enum WireProtocol: String, Codable, Sendable {
    case openAIChat, openAIResponses, anthropicMessages, geminiGenerateContent
    // 后续：geminiInteractions、appleFoundation（端侧）、applePCC（iOS 27）
}

public struct ModelSpec: Codable, Sendable {
    public let id: String, name: String, provider: String
    public let api: WireProtocol
    public let input: Set<Modality>                    // text/image/audio/pdf/video
    public let reasoning: Bool
    public let thinkingLevels: [ThinkingLevel: JSONValue]?   // 统一档位映射到各家参数
    public let contextWindow: Int, maxOutput: Int
    public let cost: Cost?                              // input/output/cacheRead/cacheWrite
    public let compat: Compat?
}

public struct Compat: Codable, Sendable {
    public var systemRole: String?                     // "developer" / "system"
    public var thinkingFormat: ThinkingFormat?         // .openAI / .anthropic / .deepseek / .zai / .qwen / .chatTemplate
    public var requiresReasoningContentOnAssistant: Bool?   // DeepSeek / GLM 带工具时必须回传
    public var imageEncoding: ImageEncoding?           // .dataURL / .rawBase64（如智谱）
    public var supportsStrictTools: Bool?
    public var extraHeaders: [String: String]?
}

public enum ThinkingLevel: String, Codable, Sendable { case off, minimal, low, medium, high, xhigh, max }
```

develop 里的 `ProviderProfile.swift` 把各家的差异写成了 `switch company`，需要改写成 `Compat` 数据。它保留下来的那些“怪癖”（比如给 Anthropic 发 `think` 参数）要记录成清单，等对照测试做好之后再逐个修正。

### 6.2 统一的事件流和推理产物

```swift
public enum LLMEvent: Sendable {
    case start(messageID: String)
    case textDelta(index: Int, String)
    case thinkingDelta(index: Int, String)
    case toolCallStart(index: Int, id: String, name: String)
    case toolCallDelta(index: Int, argumentsJSON: String)
    case toolCallEnd(index: Int)
    case reasoningArtifact(index: Int, ReasoningArtifact)
    case usage(Usage)
    case done(StopReason)                               // stop/length/toolUse/error/aborted
}

/// 不透明地保存，下一轮原样回传；换了模型就丢弃
public enum ReasoningArtifact: Codable, Sendable {
    case anthropicSignature(thinking: String, signature: String)
    case anthropicRedacted(data: String)
    case openAIEncrypted(itemID: String, encryptedContent: String)
    case geminiThoughtSignature(partIndex: Int, signature: String)
    case reasoningContent(String)                      // DeepSeek / GLM / Qwen 等
    public var producedBy: ModelRef { get }
}
```

- **按 `contentIndex` 归属**：不同内容块的事件可能交错到达，消费方要按 index 把它们放回各自的块。
- **跨模型切换**：只有“同一供应商、同一协议、同一模型”时才保留 thinking 内容和推理产物；否则丢掉推理产物，只保留文本、工具调用和工具结果。

### 6.3 协议实现要点

| 协议 | 必须支持 |
|---|---|
| OpenAI Chat Completions | compat 标志；`reasoning_content`；从 GPT-5.4 开始，`reasoning_effort` 不为 `none` 时不能带工具，遇到这种情况自动改走 Responses |
| OpenAI Responses | `store` 配合 `previous_response_id`，或者无状态模式加 `include: ["reasoning.encrypted_content"]`；厂商自带工具（web search、code interpreter、remote MCP、image generation）；`prompt_cache_key` |
| Anthropic Messages | adaptive thinking 加 `output_config.effort`（新模型上 `budget_tokens` 会返回 400）；thinking 块和签名原样回传；`cache_control`（5 分钟或 1 小时）；server tools（web search、web fetch、code execution）；MCP connector（beta）；`container.skills` |
| Gemini generateContent | 原样回传 `thought_signature`（函数调用缺少签名会返回 400）；`thinkingConfig`；之后补上 Interactions API（`previous_interaction_id`、`background`） |

**SSE 解析（HLFoundation）**：

```swift
public struct SSEParser {
    public static func events(from bytes: URLSession.AsyncBytes) -> AsyncThrowingStream<SSEEvent, Error> {
        // 按行读取：event: / data: / id: / retry:，空行表示一个事件结束；多行 data 用 \n 拼接
        // 兼容：没有 "data: " 前缀的 JSON 行（部分国内厂商）、[DONE]、注释行 ":"
    }
}
```

现有的 SSE 解析在 `APIManager.swift:2512-2662`，可以作为兼容各家怪癖的参考样本。

### 6.4 模型目录

- **数据来源**：
  - App 首次安装时，使用打包进 App 的 `catalog.json`。
  - 之后从 GitHub 上的一个静态 JSON 增量更新。这个 JSON 由脚本根据 models.dev 生成，再叠加按供应商写的修正规则。
  - 最后合并各家 `/models` 接口返回的列表（复用 `ModelRefreshService.swift` 的能力探测逻辑）。
- **版本控制**：JSON 里带 `minClientVersion` 字段，低于这个版本的客户端会忽略新加的字段。
- **不算服务端**：这是一个静态文件，不需要运维。

### 6.5 套餐和订阅

| 类型 | 支持方式 |
|---|---|
| 智谱 GLM Coding Plan | 提供独立的 Provider 类型：端点 `open.bigmodel.cn/api/anthropic`（推荐）或 `/api/coding/paas/v4`，使用单独的套餐 Key；同时申请把翰林加入官方支持的工具列表 |
| MiniMax M Plan | 端点 `api.minimax.cn/anthropic`；Key 以 `sk-cp-` 开头；通过官方接口 `/v1/token_plan/remains` 显示剩余额度 |
| Sign in with ChatGPT | 先申请 client ID；用 OIDC + PKCE（`ASWebAuthenticationSession`）登录，走 Responses API |
| OpenRouter | OAuth PKCE 换取 Key |
| **不接** | 阿里百炼、火山方舟、腾讯云的 Coding Plan（条款禁止在自建应用中使用）；Kimi Code（有 UA 白名单）；Claude 和 Gemini 的订阅 OAuth（条款禁止，已有封号案例）；GitHub Copilot（只认官方合作方） |

### 6.6 Apple 模型

```swift
public protocol LocalEngine: Sendable {
    var id: String { get }
    var isAvailable: Bool { get async }
    func stream(_ req: LLMRequest) -> AsyncThrowingStream<LLMEvent, Error>
}

@available(iOS 26.0, *)
struct FoundationModelsEngine: LocalEngine {
    // SystemLanguageModel.default.availability：设备不支持 / 未开启 Apple Intelligence / 模型未就绪 时降级
    // LanguageModelSession(tools:instructions:)；把 AgentTool 包装成 FoundationModels.Tool
    // 端侧上下文约 4K token：只用于标题、路由、摘要、分类、提取等小任务
}

@available(iOS 27.0, *)
struct PCCEngine: LocalEngine { /* PrivateCloudComputeLanguageModel；需要 managed entitlement；32K 上下文 */ }
```

- iOS 27 上，可以把 HLModels 里的供应商包装成 `LanguageModel`，复用系统的 Session 和工具调用机制（具体以 WWDC26 文档为准）。
- **PCC 模型作为免 Key 新用户的默认模型**，前提是拿到 entitlement，并处理好每日配额用完后的降级。

### 6.7 端侧推理（llama.cpp）

- 依赖 llama.cpp 官方发布的 XCFramework（仓库里的 `build-xcframework.sh`，或 Releases 里的 xcframework 压缩包），自己写一层薄封装。
  - 需要用到的 C API：`llama_model_load_from_file`、`llama_init_from_model`、`llama_tokenize`、`llama_decode`、sampler chain、chat template。
  - 参考 llama.cpp 仓库里的 `examples/llama.swiftui`。
- **模型管理**：
  - 用后台 `URLSession` 下载，支持断点续传，用 SHA256 校验。
  - 根据设备内存（`os_proc_available_memory`）推荐合适的量化档位。
  - 迁移来源：`ModelDown.swift:27`（`DownloadManager`）。
- **工具调用**：用 GBNF 语法约束输出的 JSON，或者使用模型自带的工具调用模板。
- **MLX Swift 作为备选**：如果之后需要端侧多模态模型或更快的推理速度，再评估是否引入。

### 6.8 其他模态

| 模态 | 方式 |
|---|---|
| 实时语音 / 全模态 | `URLSessionWebSocketTask` 接入 OpenAI Realtime、Gemini Live、Qwen Omni |
| 图片生成和编辑 | 统一的 `ImageGenRequest`，覆盖 gpt-image、Gemini Image、Seedream、Qwen-Image 等；iOS 18.4 以上可以用端侧的 `ImageCreator` |
| 视频生成 | 异步任务加轮询查询；切到后台时配合后台任务；完成后发本地通知 |
| ASR / TTS | 在线用各家 API；离线用 SpeechAnalyzer（iOS 26）、`SFSpeechRecognizer`（iOS 18）和 `AVSpeechSynthesizer` |
| Embedding / Rerank | 统一接口，本地实现是 `NLContextualEmbedding` |

---

## 7. 现有功能升级对照表

| 现有功能 | 现有代码 | 2.0 |
|---|---|---|
| 聊天 | `ChatView.swift`、`ChatViewComponents.swift`、`ChatViewBottom.swift`、`APIManager.swift:4130` | 改成基于 Run 的会话；会话树和分支；成果物侧栏；用 HLText 渲染 |
| 视觉 | `VisionView.swift`、`VisionAPI.swift:18` | 实时视觉模式；文档结构化识别；接入视觉智能 |
| 知识背包 | `KnowledgeListView.swift`、`KnowledgeWritingView.swift`、`KnowledgeAPI.swift` | 本地混合检索；用 HLEditor 编辑；导入改用 HLDocuments |
| 记忆 | `MemoryArchive.swift`、`MemoryArchiveView.swift`、`APIManager.swift:123-288` | 结构化记忆，可以查看、编辑，能追溯来源 |
| 代码 / 画布 | `CodeServices.swift`（Piston 服务已失效）、`CanvasServices.swift` | 并入口袋计算机和成果物 |
| 搜索 / 网页阅读 | `WebSearchTool.swift`、`WebReadTool.swift` | 优先用厂商自带的搜索；浏览器 Agent；正文提取自研 |
| 系统工具 | Map / Weather / Calendar / Health 等服务文件 | 统一到 `AgentTool` 协议和权限分级 |
| 翻译词典 | `TranslationDic.swift`、`TranslationDicView.swift`、`ToolsAPI.swift:13` | 默认用 Translation 框架离线翻译，模型翻译作为增强 |
| 语音 | `TextToSpeech.swift`、`VoiceInputView.swift` | SpeechAnalyzer、系统语音、实时语音模型 |
| 提示词库 | `PromptRepo.swift`、`PromptRepoView.swift` | 升级为 Skills，旧提示词一键转换 |
| 文本优化 | `SystemOptimizer.swift`（标题 :976、搜索改写 :383 等） | 优先用 Foundation Models 在端侧完成，不可用时退回云端模型 |
| 本地模型 | `ModelServices/`、`ToolsAPI.swift` 里的 `LLM(` 调用 | HLLocal（llama.cpp + Foundation Models） |
| 模型 / Key 管理 | `ModelsView.swift`、`APISettingView.swift`、`ModelRefreshService.swift`、`APIBalance.swift` | 远程模型目录；能力标签；Key 改存 Keychain；显示套餐额度 |
| 快捷工具 | `QuickToolsView.swift` | 改成基于 Skills 和 Intents 的快捷入口 |

---

## 8. 数据、迁移与合规

### 8.1 新的数据模型（SwiftData + CloudKit）

需要遵守 CloudKit 的约束：所有属性都是可选的或者有默认值；不能使用 `@Attribute(.unique)`；关系必须是可选的。**生产环境的表结构只能增加字段，不能删除或改名。**

| 实体 | 是否同步 | 说明 |
|---|---|---|
| `HLSession` | 同步 | 会话 |
| `HLMessageNode` | 同步 | 会话树节点；带 `localOnly` 标记的节点不进入同步库 |
| `HLRun` | 同步 | 任务状态和检查点的元数据 |
| `HLArtifact` | 同步元数据 | 文件本身放在工作区（可以放进 iCloud Drive） |
| `HLMemoryItem` | 同步 | 结构化记忆 |
| `HLSkillRecord`、`HLMCPServer` | 同步 | 技能和 MCP 服务器配置（token 存在 Keychain） |
| 向量索引 | **不同步** | 存在单独的本地 store（`cloudKitDatabase: .none`）里，可以重建 |
| 健康等敏感工具的结果 | **不同步** | 存在本地 store 里 |

做法是使用两个 `ModelConfiguration`：一个同步的 store 和一个只存本机的 store。

### 8.2 从 1.x 迁移

- 1.x 的实体（`ChatRecords`、`ChatMessages` 等，见 `AI_HLY.swift:41`）**保持不动，改为只读**。
- 首次启动 2.0 时，迁移器把旧数据导入到新实体，迁移过程可以断点续跑，并显示进度。
- `APIKeys` 里的 Key 迁进 Keychain，然后清空 SwiftData 里的副本（因为 CloudKit 里可能已经同步了明文副本，需要单独评估）。
- 要用 TestFlight 拿真实的 1.x 数据（包括 CloudKit 已同步的数据）反复验证迁移，并准备好失败时的回退方案。

### 8.3 合规清单

- **5.1.2(i)**：第一次向某家供应商发送个人数据前，要明确告知用户并征得同意（每个供应商单独授权一次）。
- **5.1.3**：健康数据不存进 iCloud，不用于广告，不分享给第三方（发给 AI 模型前要征得用户明确同意）。
- **2.5.2 / 2.5.19 / 开发者协议 3.3.1(B)**：代码对用户可见；不下载可执行代码；不做隐藏功能。
- **4.7**：HTML 成果物和小程序式的内容，不得把原生 API 暴露给第三方代码。
- **隐私清单**：内置的 Python、OpenSSL 等需要附带 `.xcprivacy`。
- **各家条款**：Coding Plan 按 6.5 的结论执行。

---

## 9. 路线图与任务拆分

### 9.1 阶段总览

| 阶段 | 目标 | 完成的标志 |
|---|---|---|
| M0 基建 | 拆包、测试框架、恢复代码执行、删掉无用的依赖 | 新的包可以编译，测试能跑通；代码执行功能恢复 |
| M1 模型层和渲染 | HLModels 的四种协议和模型目录；HLText 只读模式；替换掉旧的请求路径 | 聊天功能和 1.x 一致；新模型可用；去掉 MarkdownUI 等 3 个依赖 |
| M2 Agent 内核 | Run、会话树、压缩、审批、工作区、成果物；迁移工具；迁移数据 | 能完成“准备明天的会议”这样的完整任务 |
| M3 口袋计算机和扩展 | JS、Pyodide、SQLite、图表、浏览器 Agent；HLDocuments；MCP、Skills、Coding Plan；HLEditor 编辑模式 | 第三方依赖只剩下引擎级的组件和 LaTeX 兜底 |
| M4 iOS 深度适配 | Intents、快捷指令自动化、分享扩展、小组件、控件、实时活动、后台任务、Spotlight；iPad 工作台；Liquid Glass | 不打开 App 也能派任务、看进度、做审批 |
| M5 端侧智能 | Foundation Models、llama.cpp 封装、本地向量、语音、离线翻译；iOS 27 的 `LanguageModel` 和 PCC；HLMath 完整版 | 离线翰林可用；外部依赖只剩 llama.cpp 和 Pyodide |
| M6 腕上翰林（watchOS） | 手表端 App（`HanlinWatch`）、AI 卡片流、Agent 状态监控与抬腕审批、后台会议录音与打点、实时语音撰写速记、WatchConnectivity 双向同步与表盘/Smart Stack 小组件 | 抬腕可看进度、做审批、一键录会议并自动回传 iPhone 生成纪要 |

M1 和 M2 是主线，必须串行完成。HLText、HLMath、iPad 界面和系统集成可以和主线并行推进。

### 9.2 M0 任务（可以马上开始）

1. 删除 RichTextKit：去掉 `ChatViewComponents.swift:19` 的 import 和 `:115` 的 `RichTextContext`，以及 SPM 里的引用。
2. 创建 `Packages/HanlinKit`，先放入 HLFoundation 和 HLModels 的空壳，以及对应的测试 target，并接进 Xcode 工程。
3. HLFoundation：`JSONValue`、`SSEParser`、`KeychainStore`、`Logger`（基于 `os.Logger`）。
4. **SSE 对照样本录制工具**：在 Debug 包里加一个开关，把各家的原始 SSE 流保存成 `Tests/Resources/Fixtures/<provider>/<case>.sse`。
5. 把 develop 里的 `AIChunk`、`AIProviderClient`、`AISettingsStore`、`Embeddings` 迁进 HanlinKit 并重新命名，同时记录 `ProviderProfile` 里保留的怪癖清单。
6. **临时恢复代码执行**：`execute_python_code` 改用厂商自带的代码执行工具（OpenAI code interpreter 或 Anthropic code execution）；不支持的模型给出明确提示。
7. 修正 `CLAUDE.md` 和 `AGENTS.md` 里过时的路径（例如 `APIManager` 实际在 `Services/ChatServices/` 下）。
8. 增加 CI 构建脚本（`xcodebuild build test`），在本地也能一条命令跑完。

### 9.3 M1 拆分

- HLModels：`ModelSpec`、`Compat`、`LLMEvent`、`ReasoningArtifact`，以及四个 `WireProtocol` 的实现（先做 Chat 和 Anthropic，再做 Responses，最后做 Gemini）。
- 模型目录：打包进 App 的 `catalog.json` 加 GitHub 静态更新；写生成脚本（放在仓库的 `Scripts/catalog/` 下）。
- **替换路径**：先给 `APIManager.sendStreamRequest`（:4130）加一个开关，在新旧两条实现之间切换，用对照样本验证一致后再删掉旧路径。
- HLTextModel 和 HLTextKit 的只读模式，替换掉 `MarkdownLaTeXView`；公式暂时用 LaTeXSwiftUI 以附件形式兜底。

---

## 10. 测试与质量

- **协议回放测试**：每家供应商、每种场景（纯文本、思考、工具调用、多轮带签名、报错、截断）都有一份 SSE 样本。断言内容包括产生的事件序列，以及下一轮请求体里是否正确回传了推理产物。
- **Markdown 测试**：跑一遍 CommonMark 和 GFM 官方规范的用例；用属性测试验证往返一致（`parse ∘ serialize`）；用流式切片测试验证同一段文本按任意位置切分追加，最终结果都一样。
- **HLMath 测试**：用快照测试（渲染成 PNG 后比对）覆盖 KaTeX 支持列表里的常用子集。
- **Agent 测试**：用假模型（按脚本返回 `LLMEvent`）驱动 `AgentLoop`，覆盖审批、中途插话、压缩、断点续跑。
- **迁移测试**：准备 1.x 的数据库样本，验证导入结果是否完整、正确。
- **性能基线**：1 万字回复流式渲染时每帧的耗时；会话列表滚动不掉帧；Pyodide 冷启动时间；端侧模型首个 token 的延迟。

---

## 11. 风险与待确认事项

| 风险 | 影响 | 应对 |
|---|---|---|
| Pyodide 的审核风险和包体积 | 可能被拒，安装包变大 | 资源全部打包进 App，代码可见、可编辑；考虑按需下载资源包（On-Demand Resources，属于数据，不是代码） |
| WebContent 进程在内存紧张时被系统回收 | Python 任务中断 | 每次运行前后都同步工作区，失败时自动重试 |
| HLMath 和表格排版的工作量 | M5 延期 | 分期交付，保留 LaTeXSwiftUI 兜底 |
| iOS 后台运行时间有限 | 长任务被中断 | 检查点和断点续跑；iOS 26+ 用 `BGContinuedProcessingTask`，iOS 27+ 用 `LongRunningIntent` |
| CloudKit 表结构只能增加字段 | 迁移不可逆 | 新建实体，旧实体改为只读；先在开发环境演练 |
| 各家协议持续变化 | 适配跟不上 | 远程模型目录、compat 标志、对照样本回放 |
| iOS 27 细节未核实 | 设计可能需要调整 | PCC 配额、Core AI 框架、Siri AI 的开放范围等，落地前再查一次文档 |
| FinanceKit 的 entitlement 和地区限制 | 功能可能做不了 | 列为可选 |
| 智谱 Coding Plan 对通用客户端只做“次级调度” | 高峰期体验差 | 在界面上说明；同时申请加入官方工具列表 |

---

## 12. 参考索引

### 12.1 仓库内（develop @ d993c19）

| 主题 | 位置 |
|---|---|
| 数据容器 | `AI_HLY/AI_HLY.swift:34`（`AppDataManager`）、`:41`（`ModelContainer`） |
| 流式数据结构 | `AI_HLY/Services/ChatServices/APIManager.swift:22`（`StreamData`）、`:50`（`RequestMessage`） |
| 请求入口 | `APIManager.swift:4130`（`sendStreamRequest`） |
| 远程模型处理 | `APIManager.swift:2185`（`processRemoteModel`）；SSE 解析 `:2512-2662`；工具分发 `:2678-3555` |
| 本地模型处理 | `APIManager.swift:1380`（`processLocalModel`） |
| 消息格式化 | `APIManager.swift:1539`（`buildFormattedMessages`） |
| 系统提示词 | `APIManager.swift:998`、`:1159` |
| 记忆 | `APIManager.swift:123-288` |
| 知识检索 | `APIManager.swift:1940-2143`、`AI_HLY/Services/KnowledgeServices/KnowledgeAPI.swift:11` |
| 图片生成 | `APIManager.swift:3837` |
| 工具定义 | `Packages/HanlinKit/Sources/HLTools/ChatTools.swift`（buildMemoryTools） |
| AICore 骨架 | `AI_HLY/Services/AICore/`（`Chunk/AIChunk.swift`、`Provider/AIProviderClient.swift`、`Provider/ProviderProfile.swift`、`Provider/AISettingsStore.swift`、`Support/Embeddings.swift`） |
| 过渡渲染器 | `AI_HLY/Views/Components/MarkdownLaTeXView.swift` |
| 文件提取 | `AI_HLY/Services/ChatServices/FileContentExtraction.swift` |
| 网页提取 | `AI_HLY/Services/ChatServices/WebReadTool.swift` |
| 代码执行（已失效） | `AI_HLY/Services/ChatServices/CodeServices.swift:10` |
| 系统工具 | `HealthServices.swift:5`、`CalendarService.swift:20`、`MapServices.swift:14`、`WeatherServices.swift:12`、`TextToSpeech.swift:13` |
| 模型刷新和能力探测 | `AI_HLY/Services/APIServices/ModelRefreshService.swift` |
| 本地模型下载 | `AI_HLY/Services/ModelServices/ModelDown.swift:27` |
| 预置数据 | `AI_HLY/Services/DataServices/PreLoad.swift`、`InfoServices.swift`（供应商端点 :261-467） |
| 现有 Intent | `AI_HLY/VisionIntent.swift:12` |

### 12.2 Agent 和模型层

- Pi（原 badlogic/pi-mono）：https://github.com/earendil-works/pi
  - `packages/ai/src/types.ts`：`KnownApi`、Model 字段、事件类型
  - `packages/ai/README.md`：thinking、工具调用、跨供应商切换、OAuth
  - `packages/ai/catalog/README.md`：模型目录的生成和远程下发
  - `packages/agent/README.md`：Agent 循环、钩子、steer 和 followUp
  - `packages/coding-agent/docs/session-format.md`：树状会话 v3
  - `packages/coding-agent/docs/compaction.md`：上下文压缩
  - `packages/coding-agent/docs/mcp.md`：MCP 的 direct / deferred / codemode
- OpenClaw 运行时架构：https://docs.openclaw.ai/agent-runtime-architecture
- Cherry Studio：https://github.com/CherryHQ/cherry-studio（`packages/aiCore`，npm 包 `@cherrystudio/ai-core`）
- Anthropic 的 Agent 构建实践：https://www.anthropic.com/research/building-effective-agents
- models.dev：https://models.dev（数据接口 `https://models.dev/api.json`）

### 12.3 协议文档

- OpenAI 迁移到 Responses：https://developers.openai.com/api/docs/guides/migrate-to-responses
- OpenAI 弃用说明：https://developers.openai.com/api/docs/deprecations
- Anthropic adaptive thinking：https://platform.claude.com/docs/en/build-with-claude/adaptive-thinking
- Anthropic 提示缓存：https://platform.claude.com/docs/en/build-with-claude/prompt-caching
- Anthropic MCP connector：https://platform.claude.com/docs/en/agents-and-tools/mcp-connector
- Anthropic Skills：https://platform.claude.com/docs/en/build-with-claude/skills-guide
- Gemini Interactions：https://ai.google.dev/gemini-api/docs/interactions
- Gemini thought signatures：https://ai.google.dev/gemini-api/docs/thought-signatures
- DeepSeek Anthropic 兼容：https://api-docs.deepseek.com/guides/anthropic_api
- DeepSeek 思考模式：https://api-docs.deepseek.com/guides/thinking_mode
- 智谱 Claude 兼容：https://docs.bigmodel.cn/cn/guide/develop/claude/introduction
- MCP 规范：https://modelcontextprotocol.io/specification
- MCP Swift SDK：https://github.com/modelcontextprotocol/swift-sdk
- Agent Skills 规范：https://agentskills.io
- OpenRouter OAuth PKCE：https://openrouter.ai/docs/use-cases/oauth-pkce

### 12.4 套餐条款

- 智谱 Coding Plan：https://docs.bigmodel.cn/cn/coding-plan/quick-start、https://docs.bigmodel.cn/cn/coding-plan/tool/others
- z.ai FAQ：https://docs.z.ai/devpack/faq
- MiniMax M Plan：https://platform.minimax.cn/docs/m-plan/faq.md
- 阿里百炼：https://help.aliyun.com/zh/model-studio/coding-plan
- 火山方舟：https://docs.volcengine.com/docs/82379/1925114
- 腾讯云：https://cloud.tencent.com/document/product/1823/130092
- Kimi Code：https://www.kimi.com/code/docs/kimi-code/membership.html
- Sign in with ChatGPT：https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites、https://developers.openai.com/siwc/quickstart
- Claude 法律与合规：https://code.claude.com/docs/en/legal-and-compliance
- Gemini CLI FAQ：https://geminicli.com/docs/resources/faq/

### 12.5 Apple 平台

- App 审核指南：https://developer.apple.com/app-store/review/guidelines/
- 开发者协议：https://developer.apple.com/support/terms/apple-developer-program-license-agreement/
- App Intents：https://developer.apple.com/documentation/appintents
- WWDC25 App Intents 新功能：https://developer.apple.com/videos/play/wwdc2025/275/
- WWDC26 iOS 指南：https://developer.apple.com/wwdc26/guides/ios/
- WWDC26 Foundation Models：https://developer.apple.com/videos/play/wwdc2026/241/（另见 /242/、/339/）
- WWDC26 App Intents：https://developer.apple.com/videos/play/wwdc2026/345/
- Siri AI 开发者预览：https://developer.apple.com/documentation/appintents/siri-ai-developer-preview
- BGContinuedProcessingTaskRequest：https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtaskrequest
- Foundation Models：https://developer.apple.com/documentation/foundationmodels
- ActivityKit：https://developer.apple.com/documentation/activitykit
- TextKit 2 示例 “Using TextKit 2 to interact with text”：https://developer.apple.com/documentation/uikit/textkit/using_textkit_2_to_interact_with_text
- NLContextualEmbedding：https://developer.apple.com/documentation/naturallanguage/nlcontextualembedding
- Translation：https://developer.apple.com/documentation/translation
- SpeechAnalyzer：https://developer.apple.com/documentation/speech
- UIDesignRequiresCompatibility：https://developer.apple.com/documentation/bundleresources/information-property-list/uidesignrequirescompatibility

### 12.6 自研模块参考

- CommonMark 规范：https://spec.commonmark.org；GFM 规范：https://github.github.com/gfm/
- markdown-it（解析器架构）：https://github.com/markdown-it/markdown-it
- swift-markdown（语法树设计）：https://github.com/swiftlang/swift-markdown
- ProseMirror（文档模型、transform、step）：https://prosemirror.net/docs/guide/
- STTextView（TextKit 2 实践）：https://github.com/krzyzanowskim/STTextView
- iosMath / SwiftMath（公式排版）：https://github.com/kostub/iosMath、https://github.com/mgriebling/SwiftMath
- OpenType MATH 表：https://learn.microsoft.com/typography/opentype/spec/math
- KaTeX 支持的语法：https://katex.org/docs/supported.html
- ZIP 规范 APPNOTE：https://pkware.cachefly.net/webdocs/casestudies/APPNOTE.TXT
- OOXML（ECMA-376）：https://ecma-international.org/publications-and-standards/standards/ecma-376/
- WHATWG HTML 分词：https://html.spec.whatwg.org/multipage/parsing.html#tokenization
- Readability：https://github.com/mozilla/readability
- Pyodide：https://pyodide.org、https://github.com/pyodide/pyodide
- Python on iOS：https://docs.python.org/3/using/ios.html
- llama.cpp：https://github.com/ggml-org/llama.cpp（`build-xcframework.sh`、`examples/llama.swiftui`）
- MLX Swift（备选）：https://github.com/ml-explore/mlx-swift

### 12.7 竞品

- Cherry Studio 移动端：https://github.com/CherryHQ/cherry-studio-app
- WorkBuddy：https://www.workbuddy.cn/docs/workbuddy/Overview
- Chatbox 1.24（移动端 Work Mode）：https://chatboxai.app/en/blog/chatbox-1-24
- Kelivo（iOS 上的 iSH 沙箱）：https://github.com/Chevey339/kelivo
- LobeHub：https://lobehub.com/docs/usage/start
- Claude 移动端连接器：https://support.claude.com/en/articles/11176164

---

## 13. 决策记录

| 日期 | 决策 |
|---|---|
| 2026-11-23 | 留在现有仓库，作为同一个 App 升级，重写核心 |
| 2026-11-23 | 不做服务端，只做 iOS / iPadOS 原生 Agent |
| 2026-11-23 | 部署目标 iOS 18，同时适配 26 和 27 |
| 2026-11-23 | 借鉴 Pi 的设计，用 Swift 自研内核，不移植 Pi 的代码 |
| 2026-11-23 | Markdown 渲染、公式、富文本编辑统一为 HLText，基于 TextKit 2，以 Markdown 为唯一真相 |
| 2026-11-23 | Coding Plan 只接智谱、MiniMax；Sign in with ChatGPT 先申请；其余不接 |
| 2026-11-23 | MCP 只走 HTTP；Skills 只包含说明文字和解释型脚本 |

### 供应商目录核验（2026-11-23）

以仓库预置的 27 个在线模型供应商为范围。下表的 HTTP 状态来自未携带凭据的只读 GET。200 行的数量是该次公开响应的原始记录数；401/403 只能说明端点拒绝了匿名请求。账户级验证需要使用对应厂商的 Key。目录 ID 可以对应聊天、图像、音频、嵌入等不同接口。当前五份完整公开响应已用 App 共用的 Swift 解码器回放，逐项比较原始 ID 和顺序。

| 厂商 | 官方资料 | 目录观测及待验条件 |
|---|---|---|
| 智谱 | [模型概览](https://docs.bigmodel.cn/cn/guide/start/model-overview.md) | 原域名下的 `/api/paas/v4/models` 返回 401；保留 v4 前缀。 |
| 通义千问／百炼 | [工作空间目录 API](https://help.aliyun.com/zh/model-studio/list-models) · [OpenAI 兼容地址](https://help.aliyun.com/zh/model-studio/use-chat-client-or-development-tool/) | 项目使用的按量付费兼容地址 `/compatible-mode/v1/models` 返回 401；工作空间目录和套餐地址另行区分。 |
| DeepSeek | [目录](https://api-docs.deepseek.com/api/list-models/) · [思考模式](https://api-docs.deepseek.com/guides/thinking_mode/) | 官方 `/models` 返回 401。Chat 工具续聊保留原始 reasoning_content。 |
| 豆包／火山方舟 | [模型 API](https://console.volcengine.com/ark/region%3Acn-beijing/docs/models-api) · [账号接入点列表](https://docs.volcengine.com/docs/ark/inner-describe-model-endpoints-api?lang=zh) | 推理域名下 `/api/v3/models` 返回 401；客户自己的 Endpoint ID 还需账号管理面验证。 |
| Kimi | [官方模型公告](https://platform.kimi.ai/blog/posts/Kimi_API_Newsletter) | 中国区 Moonshot 的 `/v1/models` 返回 401；内置快照选择中国区目录。 |
| 腾讯混元 | [兼容接口及差异](https://cloud.tencent.com/document/product/1729/111007) | `/v1/models` 返回 401；生文和生 3D 是不同接口。 |
| 阶跃星辰 | [查询 Model 列表](https://platform.stepfun.com/docs/zh/api-reference/models/list) | 官方 Bearer 目录 `/v1/models` 返回 401。 |
| 百度千帆 | [模型列表](https://cloud.baidu.com/doc/qianfan-api/s/5mwbqlqos) | `/v2/models` 返回 403；读取 id、features 和 architecture。目录还区分每个模型支持的协议路径。 |
| MiniMax | [文本接口](https://platform.minimaxi.com/document/ChatCompletion?key=667bdde33be2027f69b71d4c) | 项目原域名与 minimaxi.com 的 `/v1/models` 均返回 401。App 根据用户配置的原域名构造目录，保留账户边界。 |
| 小米 MiMo | [模型目录](https://mimo.mi.com/docs/en-US/api/model/list-models-get) · [Chat](https://mimo.mi.com/docs/en-US/api/chat/openai-api-post) | `/v1/models` 返回 401；官方支持 api-key 和 Bearer，工具续聊支持 reasoning_content。 |
| 美团 LongCat | [模型列表](https://longcat.chat/platform/docs/zh/api/models.html) | `/openai/v1/models` 返回 401；另有独立 Anthropic 前缀。 |
| 零一万物 | [开放平台](https://platform.lingyiwanwu.com/) | 原模型端点返回 410 和 model_service_closed。已移除预置供应商及模型；历史消息继续可读。 |
| OpenRouter | [SDK 目录](https://openrouter.ai/docs/client-sdks/typescript/api-reference/models/models) · [推理数据](https://openrouter.ai/docs/guides/best-practices/reasoning-tokens) | 公开目录 200，477 条；App 使用带 Key 的 `/api/v1/models/user` 反映账户偏好及限制，支持 links.next。 |
| 硅基流动 | [模型列表](https://api-docs.siliconflow.cn/docs/api/models-get) · [推理参数](https://api-docs.siliconflow.cn/docs/userguide/capabilities/reasoning) | 中国区 `/v1/models` 返回 401。请求全部类型，保留 Pro/ 和组织前缀；推理编排使用 enable_thinking 和 thinking_budget。 |
| 魔搭 | [API-Inference 指南](https://www.modelscope.cn/headlines/article/436665) | 推理域名目录 200，38 条。模型社区仓库总数与推理目录不同。 |
| Gitee 模力方舟 | [官方文档](https://moark.com/docs/) | 原 ai.gitee.com 推理目录 200，201 条，含非聊天模型。 |
| 302.AI | [列出模型](https://doc.302.ai/147522038e0) | `/v1/models` 返回 401；保留所有类型，不加 llm=1 筛选。 |
| AIHubMix | [官方查询说明](https://skills.aihubmix.com/en/s/aihubmixApi/) | 公开目录 200，674 条。官方另外区分账户授权范围；公开标签不能证明实际模态能力。 |
| Poe | [List available models](https://creator.poe.com/api-reference/listModels) | 公开目录 200，301 条；接入 architecture 和 supported_features。 |
| CherryIN | [控制台和模型说明](https://docs.cherryin.ai/zh/docs/newapi/faq/) | `open.cherryin.net/v1/models` 返回 401。Key 的模型权限需单独验证。 |
| N1N | [官方平台](https://api.n1n.ai/) · [Chat 文档](https://docs.n1n.ai/413680010e0) | `/v1/models` 返回 401。不同令牌的目录及模型能力需分别验证。 |
| iFlow | [官方停服公告](https://vibex.iflow.cn/t/topic/4819) | 原端点 404；官方宣布 API 与模型库于 2026-04-17 关闭，已移除预置供应商及模型。 |
| OpenAI | [模型列表](https://developers.openai.com/api/reference/resources/models/methods/list) | `/v1/models` 返回 401；具体模型可能要求 Responses、音频或图像接口。 |
| Anthropic | [List Models](https://platform.claude.com/docs/en/api/models/list) | `/v1/models` 返回 403；原生协议按 has_more 和 last_id 继续分页。 |
| Google Gemini | [Models](https://ai.google.dev/api/models) | `/v1beta/models` 返回 403；原生协议使用 nextPageToken 获取后续页。 |
| xAI | [Models](https://docs.x.ai/developers/rest-api-reference/inference/models) | `/v1/models` 返回 401；按账户目录拉取。 |
| Perplexity | [官方接口索引](https://docs.perplexity.ai/llms.txt) · [Agent 目录](https://docs.perplexity.ai/api-reference/models-get.md) | 旧 Sonar 聊天路径推导的 `/models` 返回 404。已新增独立 Orchestrator 供应商，目录和聊天共用 /orchestrator/v1 前缀，原 Sonar 会话保持原路径。官方 Orchestrator 目录匿名 GET 返回 401，仍需账户验证。[Orchestrator 快速开始](https://docs.perplexity.ai/docs/orchestrator/quickstart) |

尚待验证的项目包括带 Key 的账户范围、非聊天模型的专用运行路径、模型级参数边界和真实多模态请求。models.dev 仅用于离线补全；代码不应把其中缺失的模型从厂商实时目录中过滤。

### 目录更新核验（2026-11-24）

安装包内目录的修订号为 `1795478402`，包含 20 家供应商的 1,108 条模型元数据。使用同一份 models.dev 快照和修订号重新运行 `scripts/catalog/generate.py`，输出逐字节一致。厂商实时目录仍决定用户可以发现哪些模型。

模型设置和请求构造共用有效目录。回放覆盖新版安装、重启恢复、拒绝旧版、响应损坏、断网、404 和写盘失败。当前发布地址在匿名 GET 下返回 HTTP 404，线上更新尚待目录随主分支发布后验证。[GitHub 静态目录](https://raw.githubusercontent.com/CherryHQ/AI_Hanlin/main/Packages/HanlinKit/Sources/HLModels/Resources/catalog.json)

修订号 `1795478402` 加入模型名称、上下文长度、输出上限、推理档位和基础费率。用五份已保存的公开目录响应回放，1,691 个原始 ID 的顺序和内容全部匹配。其中 OpenRouter 有 471 条输出上限、239 条推理档位，Poe 有 32 条输出上限、49 条推理档位。账号目录中的请求约束在本次 App 运行期间使用，并以供应商、配置地址及凭据摘要区分。

### 工具续聊与会话回放核验（2026-11-24）

四种协议均使用同一处代码组装下一轮历史。本地回放用例覆盖一轮内两个工具、交错参数、推理签名和加密数据，并检查下一轮请求里的调用 ID 与结果。聊天消息 UUID 在流式刷新和工具分段过程中保持稳定。新保存的协议回放按供应商、模型、协议、端点和凭据摘要匹配；较早版本未绑定凭据的回放使用可见会话历史继续。真实账户多轮调用仍待验证。

### 流式中断与录制核验（2026-11-24）

SSE 回放覆盖 CR、LF、CRLF、跨事件 ID、重试间隔、心跳、命名错误和逐行 JSON。连接在 SSE 事件的终止空行之前关闭时，未完成的工具调用不会进入执行。Debug 录制开关启用时，完整轮次写为 `.sse`，中断轮次写为 `.incomplete.sse`，超过 8 MiB 的样本丢弃。使用本地 URLProtocol 持续保持连接，已验证取消文本流消费任务会停止底层 URLSession 请求。真机中断与厂商计费结果仍需单独验证。

### 模型用量事件核验（2026-11-24）

Chat、Responses、Anthropic Messages、Gemini 的服务端累计计数转换为单轮用量快照。聊天按请求 UUID 保存到回复组首条消息的可选字段 `modelUsageData`，同一轮重复快照覆盖旧值。工具续聊按轮次区分，聊天菜单汇总有总数的轮次；缺少回执时不估算费用。另以旧版消息和会话模型创建本地 SwiftData 文件，升级后核对了正文、关联与媒体字节，并重开数据库验证用量。CloudKit 环境及真实账户账单尚待核对。

### 端侧 JavaScript 画布核验（2026-11-24）

画布可创建、编辑和手动运行 JavaScript，展示 console 输出、异常与 Promise 结果。为支持停止死循环，当前通过系统 WebKit 的独立 Worker 运行 JavaScriptCore，每次运行新建非持久环境。页面策略禁用网络连接；运行阶段默认 10 秒超时，WebKit 冷启动单独限时。工作区文件接口、授权联网和 MCP 调用仍待接入。

在 iPhone 17 Pro（iOS 26.5）模拟器上，四项运行时测试覆盖计算、异常、无限循环、独立上下文、网络策略、取消和输出长度。另在内存数据库宿主中加载正式 AICanvasView，点击运行后看到 `6 × 7 = 42` 和复位的运行按钮。尚未在物理设备上验证。

### 端侧 SQL 画布核验（2026-11-24）

SQL 画布通过系统 SQLite 执行多语句脚本，可从“文件”选择 UTF-8 CSV 或 XLSX。非空工作表依次映射为 `data`、`data_2` 等，首行作为列名，导入值按文本保留。每次运行从画布当前的导入数据建立独立内存库，支持停止与超时。导入表尚未写入持久工作区，XLSX 公式读取文件已有的缓存值。

iPhone 17 Pro（iOS 26.5）模拟器的独立宿主加载正式画布，使用系统文件选择器选中双工作表样本，执行 JOIN 和数值排序，界面返回 `001 / Ada / 42`、`002 / Lin / 13`。四项 SQLite 运行时测试也在该模拟器通过。

### 端侧 Python 核验（2026-11-24）

Python 画布和聊天的 `execute_python_code` 走本机 WebKit Worker。Pyodide 314.0.8、CPython 3.14.2 标准库、NumPy、pandas、Matplotlib 和依赖随 App 打包。`scripts/runtime/fetch_pyodide.py` 用固定 npm 核心包摘要和上游锁文件的逐包 SHA-256 复现资源；5 个核心文件、13 个 wheel 和许可文件共 31,005,743 字节。设备通过 `hlpy://runtime/` 读取应用资源，代码执行与依赖准备分别限时。

在 iPhone 17 Pro（iOS 26.5）模拟器的独立内存库宿主中加载正式画布，点击运行后读到 `Offline sum: 42` 并看到了 Matplotlib 折线图。模拟器运行时测试覆盖标准库、离线请求、Python 异常、死循环超时和科学计算绘图。独立的审批状态测试通过了同意、拒绝和取消路径；带真实厂商账号的聊天工具审批、物理设备冷启动及商店审核仍待核验。当前最后一张图返回 PNG；持久工作区文件和成果物索引继续实施。

### 持久工作区与画布重开核验（2026-11-24）

普通画布每次执行都会在 `Documents/Workspaces/<UUID>/` 写入源码、文本输出及可选 PNG，整次写入完成后一次性发布目录。普通聊天的 Python 工具结果也使用工作区；已有内嵌图像继续可读。临时会话不写入这些公开目录。App 已开启“文件”App 的文件共享和就地打开。工作区保存在本机；同步到另一台设备的会话可能只有引用。

CSV/XLSX 导入成功后保存原文件副本，SQL 运行目录用 `input.json` 记录所引用的输入。iPhone 17 Pro 模拟器上的正式画布组件执行双工作表样本的求和，得到 55。完全重启独立测试宿主后，未点击运行就恢复了上次的 55；再次运行得到相同结果，磁盘上有两个独立运行目录和同一份输入。临时磁盘库测试验证旧画布、历史消息关联和旧 Python 代码块迁移后可读；已核验新文件引用可以重开。尚未验收生产 CloudKit 或物理设备。

### 原生图表核验（2026-11-24）

聊天默认提示词与 HLText 使用同一格式：Markdown 的 `chart` 围栏内包含 `mark`、横纵轴字段名 `x` / `y` 和行数组 `data`，可选 `series` 指定分组字段。已接入 Swift Charts 的柱状、折线、散点、面积图。等待闭合的流式片段与无效数据保留代码视图。iPhone 17 Pro（iOS 26.5）模拟器的独立宿主加载正式 Markdown 组件，已目视核对双系列分组柱状图的图例、坐标轴和数值横轴折线图。尚未通过真实厂商账号验证模型输出。

### 日历与提醒事项的逐次审批核验（2026-11-24）

每次调用 write_system_event 都会先展示本次写入的草稿，用户确认后才进入 EventKit 写入流程。iPhone 17 Pro 模拟器的独立宿主加载正式审批组件，展示了标题、含时区的起止时间、地点和备注。取消后测试写入次数为 0，再次提出同一事项并确认后为 1。自动化测试覆盖拒绝、任务取消、独立审批和无效参数。模拟器 App 构建通过；真实设备上的系统权限与个人日历写入仍待验证。

同一模型任务内，保存记忆、更新记忆、创建知识文档、创建网页、创建画布、编辑画布分别在首次调用时展示工具名称和请求参数。拒绝会跳过本次及同一任务内该工具的后续写入，并将拒绝结果返回模型和聊天界面。新任务重新询问，日历及提醒仍逐次确认。回归测试验证同意与拒绝的复用、跨工具和跨任务隔离，以及审批时取消不会留下授权；145 项 Swift 包测试通过，iOS 模拟器 App 构建通过。这六个工具的真实模型会话交互仍待验收。

### 停止任务与待审批工具（2026-11-24）

聊天的停止操作会取消同一任务内已注册的推理和图像生成任务，包括工具续聊的递归轮次。审批状态按请求 ID 清理。自动化测试使用正式审批组件挂起第一个写入，再停止任务，验证第一个和排队中的第二个写入均未执行；随后发起新审批，旧请求的确认无法放行新请求。另已验证停止后注册的轮次会被取消，独立新任务不受影响。148 项 Swift 包测试通过，iOS 模拟器 App 构建通过。本轮尚未在真机测量停止本地模型后的资源释放时延，亦未核验远端厂商停止计费的时间点。

### 工具参数校验与错误回传（2026-11-24）

聊天使用本轮已开放的 HLTools 定义校验工具调用。对于结构完整的调用批次，必填字段、嵌套对象、数组元素、数值类型、枚举或日期不符合定义时，该项跳过审批和执行，错误带字段路径返回；同批其他合法项继续处理。原生 Anthropic 和 Gemini 协议分别保留 is_error 和 error，Chat 和 Responses 使用关联调用 ID 的结果文本。流片段残缺、调用 ID 重复或未开放的工具仍按协议错误处理。151 项 Swift 包测试及 iOS 模拟器 App 构建通过，含正式工具目录、修正后的参数和原生协议混合结果回放。真实厂商是否按错误提示重试仍待核验。

### 会话分支、重试和旧记录（2026-11-24）

ChatMessages 通过 parentID 表示父节点，ChatRecords 保存选中分支的 activeLeafID。原有线性记录在读取时按时间恢复，重试从原回复组的起点分叉，保留旧回复、后续消息和本机协议回放。模型上下文沿选中路径取消息，独立于界面分页；会话菜单可以切换分支。聊天搜索命中其他分支时会打开包含该消息的路径。

使用临时磁盘 SwiftData 库验证了旧问题、原回复和媒体字节随升级保留，写入重试分支后重开数据库可还原两条路径及选中的新回复。iPhone 17 Pro 模拟器中的正式 ChatView 使用预置双分支，菜单切换后仍显示共用问题，回复由 Revised answer 切为 Original answer。153 项 Swift 包测试通过，模拟器 App 构建通过。尚未核验 CloudKit 多设备并发分叉，或在真实厂商会话中从点击重试到生成结束的完整流程。画布仍属于会话。

### 分支画布版本（2026-11-24）

新画布版本随产生它的消息保存。聊天请求和底部编辑器沿当前分支寻找最近版本；同批及后续工具轮次的编辑以上一次修改为基础。消息中的画布卡片可直接打开该消息所存的版本。用户从共同祖先分叉后，编辑器把修改写在当前分支末端。旧存储只有一份会话画布，在线性历史中关联到最后一条标记了画布的消息，如无标记则关联末条消息。已经分叉的旧记录关联到升级时选中的分支末端。

独立 SwiftData 磁盘库验证了旧画布与历史迁移、兄弟分支独立编辑以及关闭重开后两版内容的恢复。iPhone 17 Pro 模拟器的独立宿主使用正式工具创建并修改两个画布，正式 ChatView 切换后分别打开了两条消息各自的画布正文。153 项 Swift 包测试及模拟器 App 构建通过。真实厂商多轮编辑及跨设备 CloudKit 同步仍待验收。

### MCP 手动连接与工具结果（2026-11-24）

设置 → 工具 → MCP 服务器支持保存端点、浏览分页目录、查看输入 schema、手动输入 JSON 调用工具。SwiftData 记录配置，Bearer 令牌使用按服务器 ID 和端点隔离的本机 Keychain 条目。协议层使用 Streamable HTTP，握手完成后发送 initialized 通知，后续请求携带协商版本和会话 ID，可读取 JSON 或 SSE。超过 20 KiB 的工具结果按 UTF-8 边界保留首尾，普通调用将完整结果保存至 Workspaces 并支持分享；临时调用接口仅在内存保留完整结果。

iPhone 17 Pro 模拟器的独立宿主使用正式设置页连接本机回环 MCP 服务，发现 echo 并手动调用，界面显示了服务返回的文本。协议测试另验两页目录、SSE 通知与最终响应、超长中文和 emoji 的截断及完整文件还原。155 项 Swift 包测试通过，模拟器 App 构建通过。尚待接入聊天工具暴露、OAuth 授权、资源及提示词；真实第三方服务和跨设备配置同步尚未验收。协议参考：[Streamable HTTP](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports)、[生命周期](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle)、[工具](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)。

### MCP 资源与提示词（2026-11-24）

服务器声明 resources 或 prompts 能力后，设置页分别提供对应目录。客户端按游标读取各页；资源 URI 原样交给服务器读取，支持文本展示和二进制分享。提示词表单按服务器定义展示参数，用户填好必填项后可获取按角色排列的消息。已在 iPhone 17 Pro 模拟器使用正式页面访问本机回环服务，读到会议记录，填写 planning 后得到 Agenda for planning。协议夹具另验两页资源、二进制字节及中文参数。156 项包测试通过，模拟器构建通过；第三方互通、资源模板及变更订阅仍待验收。协议参考：[Resources](https://modelcontextprotocol.io/specification/2025-11-25/server/resources)、[Prompts](https://modelcontextprotocol.io/specification/2025-11-25/server/prompts)。

### 聊天内 MCP 工具发现与审批（2026-11-24）

每个服务器可设置按需发现（默认）、直接提供或关闭。按需模式先向模型提供服务器名称和标识，模型通过 tool_search 加载匹配的定义，在下一轮调用。直接模式在首轮提供定义。工具别名按服务器与工具名生成；发现结果只在本次任务中复用。每次远程执行前展示服务器、端点、原始工具名和参数，确认后重新核对配置。正常会话的长结果沿用工作区截断策略。

在 iPhone 17 Pro 模拟器的正式 ChatView 使用本机脚本模型与回环 MCP 服务完成两个独立会话。允许时服务端收到一次 tools/call，聊天显示 Verified reply: Hello from MCP。取消时服务端仅收到握手和目录请求，模拟模型收到取消结果。157 项 Swift 包测试及最终模拟器构建通过；代码模式、OAuth 和真实厂商端到端互通仍待验收。

### MCP 会话失效与公开服务互通（2026-11-24）

带会话 ID 的请求返回 404 后，聊天客户端将此连接标记为过期。下次发现工具时重新握手并读取目录。收到 POST 响应流中的 notifications/tools/list_changed 时，下一次发现复用连接并重读目录。远程工具审批绑定本轮目录实例，失效前的目标无法沿用旧审批执行。同一调用遇到 404 时把失败交回调用方，避免自动重发写入。回归夹具验证两次握手、三次双页发现、三次明确调用，两次旧目标尝试均未产生 HTTP 调用。158 项 Swift 包测试通过，模拟器 App 构建通过。

另使用正式 HLMCP 客户端在 macOS 上匿名连接 Microsoft Learn 公共端点，列出三个工具，并按服务返回的 schema 调用 microsoft_docs_search 查询 Azure Blob Storage，成功收到含微软文档链接的结果，预览为 20,480 UTF-8 字节。第三方验证覆盖正常握手、目录与检索；故障和变更通知使用本地协议夹具。参考：[微软开发者文档](https://learn.microsoft.com/en-us/training/support/mcp-developer-reference)、[MCP 会话管理](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports#session-management)。

### 结构化记忆与本地混合检索（2026-11-24）

聊天可保存类别、置信度与来源会话，档案可编辑正文、类别和置信度，展示来源及最近使用时间。历史条目缺失的元数据保持为空。聊天及视觉入口共用分词 BM25、已有同义词表和系统句向量的余弦相似度，向量缓存在设备内存。设备无对应语言模型时按词项检索。当前最多返回八条并更新入选条目的最近使用时间；关闭记忆时跳过召回。条数和语义阈值仍需在真实使用语料上评估。

临时磁盘旧库升级验证了正文与时间保留、缺失字段、召回、关闭开关及重开后元数据。iPhone 17 Pro 模拟器的独立宿主调用正式聊天保存与召回方法；正式档案页首次打开即展示 80% 置信度、来源会话和最近使用时间；修改分类保存后列表已更新。160 项 Swift 包测试及模拟器 App 构建通过。真实用户语料上的排序质量、物理设备大档案耗时和 CloudKit 同步仍待验收。

### 知识切片与向量空间兼容（2026-11-24）

修复知识索引在超长单行或保留的重叠行挤占下一段时停滞的问题，按字符边界切分，能容纳时保留标题上下文。嵌入按响应的 index 恢复输入顺序，兼容完全省略 index 的有序结果。重复索引、缺项、无效向量或跨批维度不一致均在替换旧切片前处理。构建成功后记录模型标识，旧记录保留未知标识，按维度兼容读取。不同已知模型、不同维度、零范数和损坏切片排除在知识评分之外。

163 项 Swift 包测试与模拟器构建通过。临时旧库验证了知识关系、原始 Float 字节和重开后的模型标识。在本机 macOS 的优化构建中，单次解码并扫描 100,000 条 384 维合成向量约 31 毫秒，匹配数量符合预期。该测量不含 SwiftData 读取、分词及 UI；真机端到端耗时、本机生成与向量存储隔离仍待验收。

### 本机知识向量与缓存重建（2026-11-24）

向量模型设置、知识编辑器和聊天检索已接入 NLContextualEmbedding。未配置模型时优先选择设备首选语言对应的本机模型，已有云端选择继续生效。索引与查询共用模型 ID、修订号和分词向量均值池化。首次缺少资源时由系统准备语言模型。

新建和重建的知识索引将 Float 矩阵原子写入设备 Caches 目录，SwiftData 保存切片正文、行号、索引版本和行数。检索发现设备端矩阵丢失时，待切片齐全后按行号从正文重建；云端模型可在知识编辑器手动重新构建。旧数据库保留原始向量字节，显式重建后切换到设备缓存，避免丢失未知模型的历史索引。

macOS 临时磁盘库实测中文设备模型生成两行向量，删除缓存并重新打开数据库，使用正式重建入口恢复矩阵；两个切片对测试查询的相似度约 0.621 和 1.000。另用旧库验证了原始向量、关系与新增可空字段。165 项 Swift 包测试通过，模拟器 App 构建成功。iPhone 17 Pro 模拟器在未配置厂商密钥时显示本机模型，点击构建后系统日志确认已请求语言资源，本轮尚未观测到下载完成；真机及 CloudKit 跨设备重建待验收。

### 知识索引完整性与同步中间状态（2026-11-24）

新设备缓存带索引版本标识和 SHA-256 校验值，仍支持读取旧格式。新切片随文档记录所属版本；使用缓存或重建前校验行号、数量、文本和版本，计算完成后再次核对当前切片。知识编辑器验证文件后显示构建状态，其他文档仍可在个别索引恢复失败时参与检索。

临时 SwiftData 磁盘库验证了混入同数量旧切片、重复行号、同长度字节损坏及重开后的中文模型重建。166 项包测试通过，模拟器 App 构建通过。上次 iPhone 17 Pro 模拟器请求首次下载 Apple 拉丁文字模型已返回 Asset download request timed out，界面重新允许构建。此次验证了错误反馈；iOS 首次下载成功和真实 CloudKit 跨设备同步仍待验收。

### 从提示词转换技能与按需加载（2026-11-24）

提示词列表向右轻扫可转换技能，保留原始提示词，重复转换打开已有技能。在技能库可修改说明和正文、启用或停用、导出带 YAML 头信息的 SKILL.md 目录。支持工具的云端聊天首轮只提供启用技能的名称、说明与路径；模型调用 read_skill 时，重新核对本次公布的路径与当前启用状态，随后返回正文。

iPhone 17 Pro 模拟器的正式聊天界面接入本机脚本模型，服务端验证首轮无技能正文及禁用技能，工具续聊收到完整正文。另验证了重复转换、禁用后按旧路径读取被拒绝，并通过系统文件选择器导出，在模拟器磁盘上核对了目录名、头信息和原文。167 项包测试与模拟器构建通过。第三方技能导入、安装前扫描、脚本运行以及生产 CloudKit 同步仍待验收。格式依据：[Agent Skills 规范](https://agentskills.io/specification)。

### 从“文件”导入技能与安装前预览（2026-11-24）

技能库支持选择单个 SKILL.md 或整个技能目录。安装前展示脚本文件、常见脚本调用、外部 HTTP(S) 地址及较大文件，可展开正文和包内文件列表。用户确认后才写入档案；已有同名技能会提示冲突。目录导入保留引用文件与其他附件，read_skill 可以按已启用技能目录内的相对路径读取文本。导出保留包内文件及原有头信息。当前解析器支持必需元数据的常用 YAML 标量写法；扫描为静态提示，未覆盖所有脚本行为。

iPhone 17 Pro 模拟器使用正式文件选择器选中测试目录，预览显示外部地址，确认后技能出现在库中。独立宿主同时验证了导入的 references/check.md 能按路径读取，保留 license 字段的主文件能完整回写。169 项 Swift 包测试和模拟器构建通过。压缩包、远程 URL、GitHub 和分享扩展导入、解释型脚本运行仍待验收。

### ZIP 和远程技能导入（2026-11-24）

技能库可从“文件”选择 ZIP，也可粘贴 HTTPS 技能文档、压缩包或公开 GitHub 仓库与技能目录链接。GitHub 通过仓库归档接口下载，仅读取所选目录的文件。所有来源共用安装预览；普通 ZIP 要能定位唯一技能或根目录的 SKILL.md。归档下载限 24 MiB，解包后沿用文件数量和字节限制，不支持多卷或 ZIP64。GitHub 子目录同样受整个仓库归档下载大小限制。

iPhone 17 Pro 模拟器实测从系统文件选择器导入包含 references 和 scripts 的 ZIP，预览显示脚本，确认后出现在库中。另从 Anthropic 公开仓库的 skills/brand-guidelines 路径实际下载、预览并安装到独立测试库。宿主验证引用文件完整、仅导入指定子目录，五个异常包（路径越界、超大文件、文件目录冲突、符号链接、CRC 不符）均被拒绝。170 项 Swift 包测试通过，模拟器 App 构建通过。分享扩展和技能脚本运行仍待验收。接口参考：[GitHub 归档下载](https://docs.github.com/en/rest/repos/contents#download-a-repository-archive-zip)。

### 已安装技能脚本的离线运行（2026-11-24）

已启用技能的 scripts 目录中的 Python 和 JavaScript 源文件可在技能库编辑，并在聊天开启代码执行时通过 run_skill_script 调用。每次执行单独展示脚本、参数及可查看的包内文本文件，确认后再次核对启用状态和包内容。离线运行时向 Python 提供 sys.argv、技能目录和同包模块，向 JavaScript 提供 argv 及 skill.readText。普通聊天的工作区保存入口源码、输出及可选图像，临时会话沿用内存结果。

172 项 Swift 包测试通过，包含带特殊字符参数、同包 Python 模块与文本资源的真实运行。iPhone 17 Pro 模拟器使用正式聊天界面连接本机脚本模型，确认后结果卡片及模型续聊均收到 meeting score=42；另一次取消后模型收到取消结果，工作区仍只有之前的一份输出。独立宿主核对了禁用后无法读取脚本及修改附件后快照失效。模拟器构建通过；真实模型选用脚本、真机及商店审核仍待验收。

### 系统快捷指令动作与调度核验（2026-11-24）

新增「问翰林」「运行技能」「翰林晨报」三个 App Intent，沿用所选文本优化模型、现有聊天服务、启用技能及工具确认。问答接收文件参数，结果可返回给后续快捷指令动作并保存到聊天记录。短任务限时 25 秒。设置页提供个人自动化说明和系统快捷指令入口。

独立模拟器宿主调用正式 perform()，使用本机测试模型验证问答收到选定技能与文本附件、技能执行、晨报返回、禁用技能被拒绝、超时与历史保存。172 项 Swift 包测试通过。Xcode 的 Metadata.appintents 包含三个自动快捷指令，iPhone 17 Pro（iOS 26.5）的系统快捷指令资料库实际显示三个条目。但从资料库点击「问翰林」显示「无法运行 App 快捷指令」，日志报告 Couldn't find AppShortcutsProvider。显式更新注册、直接链接主可执行文件及加模拟器签名重验后仍可复现。系统调度、Siri、个人自动化与真实日程尚未通过端到端验收。

iOS 27.2 模拟器通过系统「快捷指令」资料库点击「翰林晨报」，在独立测试 App 中调用本机模型并将回复写入 SwiftData 聊天记录。该用例验证了系统调度至应答保存的链路，使用的是合成回复。iOS 27 的「问翰林」接入 LongRunningIntent，向系统报告准备输入、等待模型与接收文本的进度，旧系统保留 25 秒限时。系统资料库点击「问翰林」可弹出参数输入框；设备工具在点选输入框后仍返回 TEXT_INPUT_NOT_FOCUSED，超过 25 秒的系统问答及系统取消仍待验收。

### 晨报的日历与提醒事项读取（2026-11-24）

晨报和普通聊天共用的日程工具按本地自然日查询。跨午夜且与当天重叠的事件会被纳入，结束日期当天的提醒事项会保留，次日零点起的事项会排除。工具结果标记提醒的完成状态，区分无匹配项目与来源不可读取；请求单一来源时只申请对应的 EventKit 权限。设置中关闭日程工具后，模型发起的读取会被拒绝。

174 项 Swift 包测试通过，覆盖夏令时切换的 23 小时和 25 小时日期、跨日事件、非法日期及逆序区间。iOS 模拟器 App 构建通过。真实日历与提醒事项的授权组合、个人自动化按时触发仍待验收。

### Spotlight 打开已保存的知识文档（2026-11-24）

知识背包里的文档（包括从聊天或画布保存的成果物）按标题进入受完整文件保护的本机 Spotlight 索引，使用 SwiftData 文档 UUID 定位。重命名更新已有条目，删除时移除条目。打开动作复查文档是否存在，再进入知识背包的原文编辑器。索引仅提交标题与 ID；iOS 27 支持按指定 ID 或全量重新索引。实现参考 [Apple 的实体索引文档](https://developer.apple.com/documentation/appintents/making-app-entities-available-in-spotlight)。

iOS 27.2 模拟器隔离宿主通过 Core Spotlight 实际查询验证了新建、重命名、删除，以及移除索引条目后的两种重建方式。调用正式 OpenArtifactIntent 后，界面可访问性树显示了对应文档标题和正文。系统搜索页输入、排序及点击派发仍待验证。本项覆盖已保存到知识背包的文档，工作区中独立运行的输出文件仍待接入。

### 工作区运行结果的 Spotlight 搜索与预览（2026-11-24）

持久工作区的 Python、JavaScript、SQL 运行结果和 MCP 工具输出现在可按标题搜索。画布运行时保存当前标题，旧目录从现有文件识别语言并以更新时间区分。发现过程读取目录元数据和可选标题，排除只有输入表的目录及符号链接。临时会话沿用内存结果。保存后或 App 返回前台时更新本机索引，打开时根据 UUID 重新检查工作区，并在同一页显示文本和可选 PNG。文本预览上限为 16 MiB，原文件保留在工作区。

175 项 Swift 包测试通过。iOS 27.2 隔离宿主实际保存了带图像的输出，从 Core Spotlight 查到标题，移除索引后调用指定 ID 重建并再次查到。调用打开动作后，结果页显示测试图片及文本。正式 App 模拟器构建通过。系统搜索页手动点击派发、真机与跨设备仍待验证。

### 聊天、知识文档与工作区结果接力（2026-11-24）

三个页面均可发布 Handoff 活动。活动携带协议版本、内容类型和 UUID，标题使用通用动作名。临时聊天关闭发布。接收端按 ID 重新查找，进入原聊天、知识编辑器或运行结果页。未同步的记录提示重试；运行结果仍要求接收设备已有对应的工作区文件，接力本身不传输文件。

176 项 Swift 包测试通过，覆盖活动往返、标识字段、版本及无效输入。iOS 模拟器正式构建通过。iOS 27.2 隔离宿主实际向 UIKit 场景派发测试活动，核对了聊天标题、知识文档正文、SQL 结果以及缺失记录的重试入口。该验证覆盖接收端，iPhone 与 iPad 之间由系统发现、传递活动以及生产 CloudKit 同步仍待真机验收。

### 聊天附件拖入与成果物拖出（2026-11-24）

聊天页可接收文本、网址、图片及文件选择器支持的文档。文字追加到草稿，图片和文档加入现有附件列表，仍由用户发送。批量拖入按来源顺序处理，文档在提供者交还临时 URL 前复制，并保留文件名。接收端检查模型的图片限制以及图片、文档各五项的上限。知识背包文档支持导出 Markdown 和纯文本表示，运行结果页支持拖出文本及原始 PNG。

iOS 27.2 隔离宿主使用原生 NSItemProvider 将文本、以斜杠命名的知识文档、PNG、CSV 和另一段文本一次交给正式接收器，验证顺序、文件名、文档完整正文和图片像素。176 项 Swift 包测试与 App 模拟器构建通过。iPad 分屏时从「文件」或「照片」拖入、向第三方 App 拖出的实际手势仍待验收。

### iPad 会话菜单与外接键盘命令（2026-11-24）

系统「会话」菜单提供新建对话（⇧⌘N）、发送消息（⌘Return）、停止回复（⌘.）和打开画布（⇧⌘K）。命令从当前场景获取对应页面的动作，沿用新建会话的供应商与模型校验、发送与取消流程，以及已有画布入口。

iPad Pro 13 英寸（iPadOS 26.0）模拟器实际展开系统菜单，列表页面显示新建可用，其余三项置灰。点击「新建对话」后出现正式的厂商设置校验。App 模拟器构建与 176 项 Swift 包测试通过。物理键盘按键派发及生成过程中停止回复仍待端到端验收。系统菜单显示条件见 [Apple iPad 使用手册](https://support.apple.com/en-euro/guide/ipad/ipadb4ede9db/26/ipados/26)。

### iPad 并排会话窗口（2026-11-24）

支持多窗口的设备可从会话列表长按「在新窗口打开」。SwiftUI 的 WindowGroup 以持久会话 UUID 指定目标，默认窗口保留原有标签导航。会话窗口跟随 SwiftData 记录更新；启动时的预置数据同步每个进程只运行一次。来自会话窗口的模型滚动通知限定到对应记录。会话窗口收到其他会话的接力活动时可打开对应窗口。

iPad Pro 13 英寸（iPadOS 26.0）隔离测试包使用正式 App 场景，通过列表菜单打开 Alpha 并核对消息。App 重新启动后恢复 Alpha；向该场景派发 Beta 测试接力活动后，系统同时保留两个独立窗口。移动 Beta 后两个会话标题同时可见，可访问性树分别显示两条对应消息。正式 App 模拟器构建与 176 项 Swift 包测试通过。本次验证了不同会话的窗口导航与恢复，双窗口同时运行真实模型任务仍待验收。

### iPad 三栏工作台与窄窗口导航（2026-11-24）

iPad 的列表标签页使用 NavigationSplitView 展示会话列表、当前对话和成果物。成果物栏按当前会话分支展示画布、知识卡和运行结果；展开「本机工作区」可查看跨会话保存在此设备上的输出。窄窗口可从会话进入成果物，再返回同一会话。iPhone 沿用原有导航栈。

iPadOS 26.0 模拟器验证了两个带分支的会话。切换时右栏随会话更新，未选分支的测试画布未出现；点击 SQL 结果读到了所选会话的真实工作区文件。缩窄后可从聊天进入成果物并展开本机工作区。隔离测试中将会话切换为临时模式，从成果物返回时仍保有原消息，退出到列表后该临时会话被清理，另一常规会话仍在。正式 App 模拟器构建和 176 项 Swift 包测试通过。物理 iPad 与真实模型流式生成时的多栏交互仍待验收。

### DeepSeek 模型目录与三种协议（2026-11-24）

从官方 /models 读取 context_window、max_output_tokens、输入输出模态及 effort.supported_levels，保留缺省字段和目录中新出现的 ID。使用官方域名时，切换 Messages 协议仍以 Bearer 读取同一模型目录。App 的三档思考强度对应 low、high、max，并受账号目录的模型级限制。未指定强度时保留服务端默认值。

Responses 使用官方 /responses 地址并显式关闭用户已关掉的思考模式，识别明文推理增量，续聊保留服务端返回的 reasoning 项。Messages 使用 /anthropic/v1/messages 及该协议的 thinking 和 output_config。验证覆盖目录样本、未知 ID、思考开关和三个档位、输出上限、代理路径及 Responses 续聊。178 项 Swift 包测试与 iOS 模拟器构建通过。官方目录匿名实测 HTTP 401，真实账户模型范围和推理调用仍待验证。[模型目录](https://api-docs.deepseek.com/api/list-models/) · [思考参数](https://api-docs.deepseek.com/guides/thinking_mode/) · [Responses](https://api-docs.deepseek.com/guides/responses_api/) · [Messages](https://api-docs.deepseek.com/guides/anthropic_api/)

### OpenRouter 与硅基流动向量目录（2026-11-24）

设置的向量模型页支持按供应商获取文本向量模型。OpenRouter 从 /api/v1/embeddings/models 获取独立目录，硅基流动从 /v1/models?sub_type=embedding 获取账户向量目录。保留原始模型 ID，已选择的动态模型按供应商和 ID 恢复；文档编辑器也能按已存向量空间找到对应模型。动态模型请求使用服务端默认向量维度，已有预置模型继续使用原请求参数。缺少模型标记的旧索引不与新发现的模型混用。

OpenRouter 匿名实测及 iPad 设置页面均列出 40 个模型。隔离模拟器用相同的模型 ID 分别保存并恢复两家供应商配置，使用拦截的向量应答验证原始 ID、端点、响应行排序和旧 OpenAI 模型的 1024 维参数。硅基流动目录匿名返回 401。180 项包测试通过；两家的真实付费推理与硅基流动账户可见范围仍待验证。[OpenRouter 目录](https://openrouter.ai/docs/api/api-reference/embeddings/list-all-embeddings-models) · [硅基流动目录](https://docs.siliconflow.cn/docs/api/models-get)

### Gemini 原生向量目录和知识检索（2026-11-24）

向量设置通过分页读取 Gemini 原生 /v1beta/models，按 supportedGenerationMethods 选择声明 embedContent 或 batchEmbedContents 的模型。使用原生协议的供应商模型管理页保留全部目录 ID，未添加且仅支持向量的模型可直接进入对应的向量设置。目录同时读取 inputTokenLimit 和 thinking。知识建索引与聊天召回按模型能力发送对应的原生请求；重启后首次使用已保存的模型可从模型详情恢复方法。完整目录成功后才更新该账户的方法缓存。

182 项 Swift 包测试通过，覆盖分页去重、包含聊天和向量两种能力的模型、单条调用顺序、105 条输入分批处理、零向量拒绝及从模型详情恢复。正式 App 模拟器构建通过。本次匿名访问官方目录返回 HTTP 403，账户实际目录和在线向量推理仍待凭据验证。[模型目录](https://ai.google.dev/api/models) · [原生向量接口](https://ai.google.dev/api/embeddings)

### 百度千帆目录状态与向量模型（2026-11-24）

千帆设置统一通过 Bearer 访问 /v2/models，读取展示名、输出上限、模态和协议路径。可用目录排除厂商明确标为 offline 的记录；soon_offline、未知 ID 和没有状态的记录保留。此过滤针对在线目录，不删除已保存的聊天或自定义模型。向量设置按厂商声明的类型、输出模态或接口识别向量模型，只把支持文本输入的条目提供给知识索引。预置千帆地址切换 Messages 协议后使用 /anthropic/v1/messages。

知识建索引与查询使用 /v2/embeddings，tao-8k 逐条提交，其他模型每批最多 16 条，按返回索引恢复输入顺序并检查跨批维度。回放覆盖 19 条输入、倒序响应、厂商路径、已下线与即将下线记录，以及图像输入和重排模型不进入文本向量选项。184 项 Swift 包测试通过。官方目录本次匿名请求返回 HTTP 429；账号可见模型及真实推理仍待带 Key 核验。[千帆目录 API](https://cloud.baidu.com/doc/qianfan-api/s/5mwbqlqos) · [向量 API](https://cloud.baidu.com/doc/qianfan-api/s/qmwbl45cf)

### 阿里云百炼工作空间文本向量（2026-11-24）

百炼供应商设置可填写官方向量工作空间域名。向量模型设置按 TR 能力分页查询该空间的 /api/v1/models，并通过同一域名的 /compatible-mode/v1/embeddings 建索引与检索。保留平台返回的新文本向量 ID，排除异步作业模型。未配置空间时沿用原公共兼容端点，根据返回的向量模态或官方已知同步模型 ID 识别候选；仅返回 ID 的公共目录无法判定未知模型的用途。

动态工作空间模型的选择及索引标识包含地域域名和完整模型 ID，实际调用前核对当前配置。旧版公共 text-embedding-v3 仍按原标识与 1024 维请求恢复。同步文本分别按模型批次限制处理，未知模型逐条请求。

186 项 Swift 包测试通过，覆盖分页去重、地域域名、兼容目录和批次规则。iPadOS 26 隔离模拟器重新打开旧测试库，核对原有选择、保存并重读新工作空间配置，并通过受控应答核验 23 条 v4 输入分批及顺序恢复。公共兼容目录本次匿名 GET 返回 401，工作空间账户实测与生产 CloudKit 可选字段部署仍待验收。[百炼目录](https://help.aliyun.com/zh/model-studio/list-models) · [同步文本向量 API](https://help.aliyun.com/zh/model-studio/text-embedding-synchronous-api)

### Kimi 中国区下线模型与 K3 请求（2026-11-24）

预置模型与默认连接测试改为 kimi-k3.1-pro。官方中国区目录过滤已完全下线的 ID，保留账户仍能使用的 K2.6、K2.7 和未知 ID。升级时清理退役预置，隐藏已添加的退役 Kimi 模型并清除失效优化选择。已有聊天和其他供应商的同名模型保留。目录读取厂商声明的图像、视频输入和推理能力，选择 Messages 协议时仍通过 /v1/models 获取模型清单。

K3 的 Chat、Responses 和 Messages 各自按协议设置 low、high、max，自动档省略该字段。K3 始终思考，K2.6 的 Chat 通过 thinking.type 切换。受固定采样参数约束的模型省略自定义 temperature、top_p。中国区 Messages 使用 /anthropic/v1/messages 与 Bearer 鉴权。回放核对了 Chat 思考增量和后续保存的完整推理内容。

隔离 SwiftData 库连续运行两轮升级，核对了失效预置、老账号模型的会话索引、第三方同名记录和历史文本。官方 /v1/models 匿名 GET 返回 HTTP 401，账号专属可用性及在线推理仍待验证。[当前与下线模型](https://platform.kimi.com/docs/models.md) · [模型参数](https://platform.kimi.com/docs/api/models-overview) · [模型列表 API](https://platform.kimi.com/docs/api/list-models.md) · [Messages API](https://platform.kimi.com/docs/api/messages.md)

### 智谱向量模型目录与强制思考型号（2026-11-24）

向量设置使用智谱 /api/paas/v4/models 账户目录，识别官方 embedding-2、embedding-3 以及目录明确标注向量输出的新 ID。知识索引与检索向 /api/paas/v4/embeddings 发送文本，embedding-3 每批最多 64 条；已有预置仍请求 1024 维。embedding-2 使用固定维度，不附带 dimensions；每批最多 16 条，以使满足 512 token 单条限制的输入合计不超过 8K。未知向量型号逐条发送。服务端仍负责单条文本的实际 token 校验。

GLM-5.3 和 GLM-5.3-Flash 遵循官方强制思考约束，模型设置、探测和 Chat 请求均避免发送关闭指令；其他供应商的同名模型独立处理。复核 GLM-4.6V 官方示例确认既有纯 Base64 图片表示符合该接口。65 条输入的本地回放覆盖分批、倒序应答复原、请求字段和无效维度。190 项 Swift 包测试通过。官方账户目录匿名 GET 返回 HTTP 401，账号实际目录、在线向量及视觉推理仍待带 Key 验证。[文本嵌入](https://docs.bigmodel.cn/api-reference/模型-api/文本嵌入) · [思考模式](https://docs.bigmodel.cn/cn/guide/capabilities/thinking-mode) · [GLM-4.6V](https://docs.bigmodel.cn/cn/guide/models/vlm/glm-4.6v)

### MiniMax 中国区按量模型与 M3 协议（2026-11-24）

预置与连接测试改用 MiniMax-M3.1-Flash，系统厂商地址更新为 https://api.minimax.cn/v1/chat/completions。官方按量目录过滤已完全退役的八个文本模型 ID。M2.5 和 M2.7 系列已在 2026-11-18 下线。套餐重路由与其他供应商的同名 ID 独立处理；官方说明历史付费用户仍可调用的音乐模型继续按账户实际返回保留。系统升级移除旧预置、隐藏退役的第一方自加模型，并保留历史及其他供应商记录。

Chat 与 Responses 目录使用 /v1/models；Messages 目录使用 /anthropic/v1/models 与游标。Messages 推理使用 /anthropic/v1/messages。Chat 请求拆分思考输出、可获取流式用量，并使用 max_completion_tokens。M3 和 M3.1 Flash 各自遵循协议的思考默认行为；Flash 在聊天菜单提供五档强度，自动档沿用厂商默认。Kimi K3 与 DeepSeek 的三档入口也已接到原有聊天菜单。

192 项 Swift 包测试与正式 App 模拟器构建通过。独立 SwiftData 库连续执行两轮迁移，核对了退役配置、会话索引、历史正文、第三方同名配置及老账号音乐记录。两个官方目录匿名请求均返回 HTTP 401；真实账号推理和外部服务可用性仍待验证。[模型及下线清单](https://platform.minimaxi.com/docs/faq/models.md) · [Chat 参数](https://platform.minimaxi.com/docs/api-reference/text-openai-api.md) · [Messages](https://platform.minimaxi.com/docs/api-reference/text-chat-anthropic.md) · [Responses](https://platform.minimaxi.com/docs/api-reference/responses-create.md)

### 阶跃星辰退役清理与思考档位（2026-11-24）

中国区预置的 step-2-mini、step-3 已按阶跃星辰迁移公告替换为 step-1o-turbo-vision、step-3.7-flash。官方目录按精确 ID 排除公告所列 12 个退役文本、视觉及图像模型；保留未知 ID 和其他供应商的同名记录。默认连接测试使用新预置。升级清理复用原会话索引迁移，移除退役预置，隐藏退役第一方自加模型，清理失效优化选择。

Step 5 Preview、Step 3.7 Flash 的 Chat 与 Messages 分别发送 reasoning_effort 和 output_config.effort。2603 版菜单只提供默认、low、high；基础 3.5 Flash 不发送未经官方确认的档位。Chat 采用 deepseek-style 获取结构化推理内容。标准 Messages 与模型目录按官方示例使用 Bearer。

194 项 Swift 包测试与正式 App 模拟器构建通过。隔离 SwiftData 库连续两次执行迁移，验证历史正文、仍有效的会话选择及第三方同名配置。官方目录匿名访问返回 HTTP 401，真实账号推理仍待验证。[下线与替代清单](https://platform.stepfun.com/docs/zh/guides/models/deprecations.md) · [Chat](https://platform.stepfun.com/docs/zh/api-reference/chat/chat-completion-create.md) · [Messages](https://platform.stepfun.com/docs/zh/api-reference/chat/messages-create.md)

### 小米 MiMo 直连目录与退役模型（2026-11-24）

按小米两批公告登记六个失效 ID，预置更新为 mimo-v2.6-flash。旧记录沿用隐藏迁移。官方目录统一读取 /v1/models，保留服务端返回的语音模型及新 ID。Chat 使用 max_completion_tokens；V2.6 的 Responses 显式发送思考开关，关闭时使用 none。

196 项 Swift 包测试和 iOS 模拟器构建通过。目录覆盖来自官方示例及本地夹具，账号授权、实时推理和语音调用尚待实测。[退役时间表](https://mimo.mi.com/docs/en-US/updates/deprecate) · [模型目录](https://mimo.mi.com/docs/en-US/api/model/list-models) · [Responses](https://mimo.mi.com/docs/en-US/api/chat/responses-post)

### OpenRouter 全模态目录与硅基流动下线清理（2026-11-24）

OpenRouter 主站与欧盟站的账号目录使用 Bearer 请求 /api/v1/models/user?output_modalities=all。公开目录实测返回 742 项，其中 476 项含文本输出。账号目录匿名请求返回 401；逐账号可用范围仍需对应 Key 验证。服务端仍列出的模型保留，即便已到可能移除的日期。[OpenRouter 接口定义](https://openrouter.ai/openapi.json)

硅基流动的余额查询已于 8 月 14 日停用，已移除设置按钮及网络请求。按 9 月和 11 月公告登记 15 个停用 ID，升级时沿用既有历史数据保留逻辑。12 月 4 日才计划下线的 Xing4.0-29B 仍可从账号目录发现。198 项 Swift 包测试和 iOS 模拟器构建通过。[硅基流动公告](https://docs.siliconflow.cn/docs/release-notes/overview)

### M2 远程聊天的早期文本摘要（2026-11-24）

远程模型首次请求在已知上下文窗口时按 UTF-8 字节估算文本预算，通常预留 16k 输出空间，优先保留约 20k 的近期对话。旧的完整文本轮次交给同一模型分段总结。原系统提示、当前问题与追加的搜索材料保持原序；遇到原生工具回放或附件时，整轮连同后续消息原样保留。摘要以历史资料身份送入本次请求，非取消类摘要错误回退原消息。

201 项 Swift 包测试和 App 模拟器构建通过。此阶段覆盖文本预算、长文分段及请求内替换。持久化分支摘要节点及 firstKeptID、模型报告上下文溢出后的单次重试、工具和多模态内容的预算仍待实施。

### M2 服务商上下文溢出后的单次恢复（2026-11-24）

远程对话及工具续聊在收到 HTTP 上下文长度拒绝后，可强制整理已完成的旧文本轮次，再按原协议重建请求。重试位于读取响应流和执行工具之前，沿用同一次准备好的工具定义、搜索结果与规划提示。无法缩短历史时保留原错误；第二次拒绝直接返回。模型窗口未知时，仅在服务商明确报告溢出后采用 8192 的估计窗口分段生成摘要。

203 项 Swift 包测试、App 模拟器构建通过。测试覆盖低于本地估算阈值时的强制压缩、重复溢出、无法压缩、限流及无关错误。当前覆盖响应流开始前的 HTTP 拒绝；各供应商真实账号联调、分支压缩节点和多模态预算尚待验证或实施。

### M2 工具续聊和图片输入的预算（2026-11-24）

主聊天与工具续聊均在 MCP 和本地工具组装完成后检查预算。估算包含工具参数定义、规划提示、消息内容块、原生工具参数及结果。图片块按每张 1024 token 粗估，避免将传输用 Base64 当成长文本。预算只影响是否整理早期文本，保留近期请求及原生回放内容。

205 项 Swift 包测试与 App 模拟器构建通过。新增测试覆盖工具清单、规划后缀、图片、Responses/Gemini 工具结果触发压缩，以及大图片编码不会单独引起误压缩。预算是客户端估计值，尚未按各家计费结果校准。

### M2 分支摘要持久化与重载（2026-11-24）

压缩节点通过可选的 SwiftData 二进制属性保存在首条保留消息上，记录 firstKeptID、摘要、原始文本前缀指纹和模型请求作用域。下一次压缩在相同边界复用摘要，边界后移时只总结新增区间。前缀编辑、切换凭据或不同分支边界会使旧摘要失效。临时会话与没有持久消息 ID 的续聊边界仍使用请求内摘要。

206 项 Swift 包测试和正式 App 模拟器构建通过。隔离的 macOS SwiftData 宿主用新增属性前的消息模型创建测试库，升级后验证原正文、会话关系与图片字节，保存节点后另起进程重开。相同输入的摘要调用次数从 1 降为 0。此验证未覆盖 CloudKit 跨设备同步。

### M2 远程模型轮次的迭代执行

远程聊天的工具续聊、计划生成和按计划执行共用 HLAgent.AgentLoop。每轮完成协议校验后把上下文、模型作用域、画布和计划交给下一轮，整个运行共用一个流生产任务。用户取消后，循环在进入下一轮前检查取消状态。规划被输出长度截断时，沿用长度错误处理。

仓库脚本 scripts/verify.sh 通过，包含 208 项 Swift 包测试与正式 App 模拟器构建。新增脚本化轮次测试验证 512 轮结果传递及轮间取消。真实模型长任务、运行中插话、断点恢复仍待联调或实施。

### M2 运行中插话与回复后发送（2026-11-25）

响应期间可继续输入纯文本。点击追加按钮或键盘发送时，远程工具轮会先完成当前工具批次，再把已排队的插话加入同一分支、同一轮运行的后续请求。长按追加按钮可选择「本次回复后发送」，使用下一条独立用户消息。当前回复自然结束而没有工具续聊时，剩余文字也按用户提交顺序作为后续对话发送。取消或请求失败时，尚未写入对话的文字与当前草稿一同恢复。队列位于运行内存中，应用进程被终止后的恢复仍待实施。

scripts/verify.sh 通过（210 项包测试及 App 模拟器构建）。新增 AI_HLYTests 宿主目标，iPhone 17 Pro 模拟器通过输入框复用后回车调用最新回调的 XCTest。包测试覆盖工具边界认领、确认、顺序和取消回填。手动联调可用启用工具的模型发起多步任务，工具运行时提交一条插话、再长按提交一条回复后发送，检查工具结果、插话、助手续答、后续提问的分支顺序。真实供应商端到端流程仍待验证。

### M2 中断后的待发文字恢复（2026-11-25）

普通会话在清空输入框前将排队文字保存到 SwiftData。工具插话写入分支、后续提问开始发送或取消回填草稿时，一并更新队列快照。同一安装重新启动并打开会话时，旧进程剩余的文字按各队列顺序恢复到原草稿之前。临时会话仍仅使用内存。

210 项包测试和模拟器构建通过。iPhone 17 Pro 的两项宿主测试通过，其中恢复制例用独立 SwiftData 库模拟旧进程标记，验证当前进程隔离、原草稿保留和重复加载。实际杀进程、工具执行断点续跑及 CloudKit 多设备仍待验收。

### M2 可修正的工具批次错误

完整接收一批工具调用后，若存在未声明的工具名或非 JSON 对象参数，聊天会为每个调用 ID 生成对应结果，明确指出失败原因以及同批未执行的调用，让模型可以重发。无法唯一关联的调用 ID 仍导致协议错误。Anthropic 原生流保留错误参数供校验，并在续聊时使用对象形式的工具输入和带 is_error 的结果块。

212 项包测试通过，正式 App 模拟器构建通过。测试覆盖混合批次、重复 ID 以及原生 Messages 错误结果回放。尚未使用真实供应商账号验证模型重试。

### M2 三轮工具纠错的 App 宿主验证（2026-11-25）

iPhone 17 Pro 模拟器以隔离的 SwiftData 数据库和脚本化 Chat Completions 服务运行正式聊天入口。首轮收到损坏的 create_canvas 参数，第二轮按原调用 ID 收到错误后提交修正参数，第三轮拿到画布结果并完成回复。断言核对审批一次、画布一次及最终文本。首次测试暴露了主队列 ModelContext 被后台轮次访问的问题。聊天管理器及轮次回调改为主 Actor 隔离后，同一宿主用例再次通过，日志中的 SwiftData 跨队列警告消失。

212 项包测试、模拟器构建和 3 项 App 宿主测试通过。界面输入框宿主测试仍会记录 UIKit appearance transition 警告。真实供应商自行纠错及真机性能尚待验收。

### M2 规划执行与工具续聊（2026-11-25）

规划阶段只请求计划文本，执行阶段一次性附上计划并提供工具。后续工具轮沿用已有计划。流事件同时携带内容和结束标记时，已发布的文本和推理增量会从结束通知中移除。

212 项包测试与 App 模拟器构建通过。iPhone 17 Pro 上 4 项宿主测试通过，新增脚本化会话覆盖生成计划、无效工具参数、纠正参数、最终答复四次模型请求，逐次检查执行计划出现次数，并核对界面收到的计划文本、一次审批和一份画布。尚未使用真实模型账号联调。

### M1 流式回复开头与本地 ChatML 边界

远程通用文本流和本地聊天仅移除开头完整匹配的历史发言人标签，保留普通 HTML、比较表达式和同一分片内的后续正文。流结束时输出尚未匹配完整的前缀。本地推理按完整分隔符切换为正文，ChatML 停止标记可跨 token 边界，普通 im_start 和 im_end 字符串作为正文保留。

214 项包测试、模拟器构建和 4 项 App 宿主测试通过。包内覆盖整段与逐字符输入，宿主测试验证普通工具续聊及规划执行后收到完整 HTML 正文。本地权重推理使用解析夹具验证，尚待真机实测。

### M1 智谱标签式推理流

聊天和视觉入口共用 GLM-Z1 的可选前导 think 标签解析。正文直接返回、开始和结束标签出现在同一帧、标签跨帧、流结束时只收到部分标签均有对应处理。正文中的空白和 HTML 保留，已进入正文后出现的字面标签照常显示。

215 项 Swift 包测试和 App 模拟器构建通过。解析测试遍历每个可能的两段切分位置。尚未以供应商账号验证此兼容路径。

### M1 视觉分析取消

拍照分析和追问期间均可停止。停止、清空页面或退出时取消消费任务，流终止时取消生产任务及底层网络请求。用户停止后，已经显示的部分正文可供下一次追问引用。旧请求无法用迟到的完成或错误事件覆盖新请求。

215 项包测试、App 模拟器构建及 6 项 App 宿主测试通过。新增两个 iPhone 17 Pro 用例使用静默 URLProtocol，分别覆盖未返回响应头和已返回首个 SSE 事件两个阶段，确认取消后网络传输停止且消费者退出。实际相机及线上供应商仍待真机联调。

### M2 文献检索及文件读取的错误结果

arXiv 查询按 URL 参数编码，Atom 解析区分正常空目录、服务错误条目和无效响应。文献检索与远程文件工具检查 HTTP 状态；解析或下载失败时回传工具错误。文件提取失败也会向调用方抛错。XLSX 支持内联字符串和没有共享字符串表的工作簿，读取共享字符串前校验索引。

217 项 Swift 包测试、App 模拟器构建和 8 项 iPhone 模拟器宿主测试通过，包含查询编码、Atom 错误、文本内容与错误区分及两个工作簿样例。此次网络响应用本地样例验证，未联调线上 arXiv 服务。

### M3 HLDocuments 读取 Excel 工作簿

附件文本提取（含聊天、知识导入及快捷指令）和 SQLite 工作表导入共用 HLDocuments.SpreadsheetWorkbook。通过工作簿关系按标签顺序读取表名和表数据，支持共享字符串、富文本、内联字符串、缓存公式值和稀疏列。SQLite 路径沿用原有的归档展开大小、行数、列数和单元格限制。CoreXLSX 与传递依赖 XMLCoder 已从 App 的 SPM 依赖图移除；归档内容目前仍由 ZIPFoundation 提供。

218 项 Swift 包测试和 App 模拟器构建通过。iPhone 17 Pro 上 9 项宿主测试通过，包括正常附件、错误引用、多表 SQLite 导入与稀疏列对齐。自行读写 ZIP、生成 Office 文件及 M3 整体验收仍待完成。

### M3 会话 Word 导出与附件回读

「导出聊天记录」新增 Word 文档（文本）选项。导出当前分支完整用户和助手正文、发言人和会话标题，保留段落、制表符和 Unicode 字符。HLDocuments 生成 WordprocessingML 和带 CRC32 的 stored ZIP，后台写入独立临时文件后使用系统分享。附件读取同样通过 HLDocuments 处理 Word 段落、换行和制表符。

219 项 Swift 包测试、App 构建及 10 项 iPhone 模拟器宿主测试通过。独立的 Python zipfile 和 python-docx 校验了 ZIP CRC 及段落内容，宿主测试通过附件入口成功读回导出的正文。尚未人工验证 Microsoft Word 的视觉排版及真机分享；通用 ZIP 读取和其余 Office 导出仍待完成。

### M3 SQLite 查询结果导出 XLSX

SQL 画布按语句保存同一次执行产生的结果集，每组结果按原列顺序写入一个工作表。界面预览的 1000 行与 64 KiB 截断独立于工作簿；工作簿收集限制为 10 万个单元格和 2 MiB 数据，超限可在导出入口查看原因。普通数值为数值单元格，超过 15 位精度的整数以文本保存，NULL 对应空单元格，BLOB 以带 0x 前缀的十六进制文本保存。临时画布使用内存，持久画布把 result.xlsx 与源代码和文本结果一起发布到工作区；重新打开画布或运行结果均可导出。旧运行记录仍可打开文本结果。

220 项包测试、App 模拟器构建及 11 项宿主测试通过。回归涵盖超出预览的行、多个 SELECT、包含制表符与换行的字段、64 位整数、BLOB、工作区重载以及 XLSX 再导入。独立 openpyxl 校验工作表和单元格类型，并验证公式形状的文本以普通字符串存储。真实设备的系统文件导出面板仍待验收。

### M3 PowerPoint 附件按实际页序导入

PPTX 附件通过 HLDocuments 读取演示文稿声明的幻灯片关系，按当前页序提取形状和表格中的 DrawingML 文字。保留段落、显式换行和页间空行。若页面关系或目标缺失，文件工具返回读取错误。工作簿和演示文稿共用 Office 包关系解析。

221 项包测试、App 模拟器构建和 12 项宿主测试通过。重排两页后的 PPTX 样例通过独立的格式校验，附件入口读回的页序与段落均与预期一致。此项覆盖幻灯片正文；备注、嵌入图表数据及图片 OCR 尚未验证。

### M3 原生 ZIP 读取与移除 ZIPFoundation

HLDocuments.ZipReader 读取经典单卷 ZIP 中央目录和本地头，支持 stored、原始 DEFLATE、UTF-8 文件名和数据描述符。按条目名读取并校验声明大小和 CRC32，普通读取上限为每个展开条目 128 MiB。Office 文件、SQL 表格和技能导入均使用该入口，技能包继续校验路径、符号链接、文件数和更低的展开大小限制。ZIP64、多卷和加密归档不在本期支持范围内。App 工程及 SPM 锁文件已去除 ZIPFoundation。

224 项 Swift 包测试、App 模拟器构建及 13 项 iPhone 模拟器宿主测试通过。覆盖 stored 写入再读、独立工具生成的 DEFLATE 归档、空条目、CRC 或大小不符、Office 附件与选定仓库子目录的技能导入。

### M3 PDF 扫描页的本地 OCR

PDF 附件按页读取，文字层为空或仅有空白的页面按裁剪框与旋转角度渲染，最长边限制为 2800 像素。iOS 26 及以上优先使用 Vision 文档识别，缺少结果或该请求失败时回退到准确文本识别。较早系统直接使用文本识别。各页结果按页序合并，继续沿用现有附件文本长度限制。

224 项包测试、App 模拟器构建和 14 项 iPhone 模拟器宿主测试通过。混合 PDF 用例实际生成纯图片中间页，并验证设备 Vision OCR 读出的文字位于首尾两个原生文本页之间。复杂表格版式、带少量文字层的混合扫描页和真机性能仍待验证。

### M3 原生静态 HTML 正文与移除 SwiftSoup

网页阅读、HTML 附件和网页卡片标题已接入 HLDocuments。静态文档一次扫描收集标题、Open Graph 元数据、相对图标和正文候选，根据文本长度、链接占比和语义标签选择正文范围，保留块级换行并解码字符实体。字符集可来自 BOM、HTTP 或 meta charset。SwiftSoup 已从项目及锁文件移除。swift-html-entities 仍是 LaTeXSwiftUI 的传递依赖。

227 项包测试、App 模拟器构建和 15 项 iPhone 宿主测试通过。覆盖导航与脚本、嵌套正文、实体单次解码、相对图标含端口解析、编码优先级，以及真实附件入口。此实现面向静态 HTML，动态网页 DOM 提取及跨站点抽样仍待验收。

### M3 可见 WebKit 动态网页阅读面板

`read_rendered_page` 工具在对话页弹出可见的 `RenderedPageSheet`，使用独立的非持久 `WKWebsiteDataStore` 加载 HTTP(S) 页面。用户可自行浏览动态渲染后的页面并在确认就绪后点击「读取当前页」，从渲染后的 DOM 提取标题、图标和正文进入聊天上下文；表单提交或非 GET/HEAD 导航均会先弹窗要求用户确认。

227 项 `HanlinKit` 包测试、模拟器构建及 16 项 iPhone 17 Pro（iOS 26.5）模拟器宿主测试全部通过。新增的 `RenderedWebPageTests` 使用本地回环服务验证了非持久数据存储、脚本注入后的正文提取、表单提交拒绝与允许后的页面跳转。真实跨站点动态网页抽样及真机体验仍待验收。

### M3 HLEditor 所见即所得 Markdown 编辑器

`HLTextModel` 新增纯 Swift 的 `MarkdownEditorHighlighter` 与 `MarkdownEditTransform`，在不改变原始字符索引的前提下为标题、引用、列表、任务项、代码块、公式块及行内粗体/斜体/代码/公式/链接生成 UTF-16 语法高亮区间，并提供格式工具栏变换与列表/引用智能回车续行。`HLTextKit` 新增基于 TextKit 2 的 `HLEditorView`（支持 `.rich` / `.source` 切换、键盘格式栏、输入法组合态保护及 `writingToolsBehavior = .complete`），已替换知识背包编辑页 `KnowledgeWritingView` 的原生 `TextEditor`，保留原有自动保存、Token 估算、AI 辅助操作及 `MarkdownLaTeXView` 预览模式。

231 项 `HanlinKit` 包测试、模拟器构建及 17 项 iPhone 17 Pro（iOS 26.5）模拟器宿主测试全部通过。新增的 4 项包测试与 `HLEditorViewTests` 覆盖块级/行内高亮、代码围栏隔离、中英及 Emoji UTF-16 范围、工具栏切换、列表/引用智能续行及 TextKit 2 富文本/源码切换。中文拼音组合态实机手感和超长文档编辑帧率仍待真机验收。

### M3 MCP OAuth 2.1 + PKCE、代码模式与套餐支持

- **MCP OAuth 2.1 + PKCE**：`HLMCP` 新增 `MCPOAuth`，支持 `WWW-Authenticate` / `/.well-known/oauth-protected-resource` 与授权服务器元数据发现、动态客户端注册（DCR）、`S256` PKCE、回调 `state` 校验、授权码换取令牌及 `refresh_token` 自动刷新。`HLMCPServer` 与 `MCPServersView` 接入 `ASWebAuthenticationSession`（`hanlin://oauth/mcp`），凭据隔离保存在本机 Keychain，过期前自动刷新。
- **MCP 代码模式（`codemode`）**：`HLMCP` 新增 `MCPCodeMode`（JavaScriptCore 独立上下文，注入 `mcp.tools()` / `mcp.call(name, args)` 与 `console`），带 10 秒超时、单次最多 16 次调用上限及 20 KiB 截断与工作区原文保存。聊天入口 `mcp_codemode` 执行前强制经由 `ToolExecutionApproval` 展示服务器、端点与完整脚本供用户确认。
- **Coding Plan 独立供应商**：新增智谱 Coding Plan（`ZHIPU_CODING`，默认 `https://open.bigmodel.cn/api/anthropic/v1/messages`）与 MiniMax M Plan（`MINIMAX_MPLAN`，默认 `https://api.minimax.cn/anthropic/v1/messages`），并在 `HLModels` 接入 `MiniMaxPlanQuota`（`/v1/token_plan/remains`）及设置页剩余额度查询与调度提示。

235 项 `HanlinKit` 包测试、模拟器构建及 17 项 iPhone 17 Pro（iOS 26.5）模拟器宿主测试全部通过。M3 规划范围内的核心能力与去依赖目标已全部实现（外部依赖仅余引擎级的 `LLM.swift` 与公式兜底 `LaTeXSwiftUI`）；真实第三方 OAuth 服务器、套餐实账及真机长时运行仍待联调验收。

### M4 后台续跑、实时活动、锁屏通知审批、跨进程投递与生物识别锁定

- **后台长任务续跑（`BackgroundRunManager`）**：对话响应启动时自动申请后台时间（iOS 26+ 提交 `BGContinuedProcessingTaskRequest`，iOS 18 沿用 `beginBackgroundTask`），到期前取消当前响应任务以保留已生成的检查点与排队草稿；`AI-HLY-Info.plist` 已登记 `BGTaskSchedulerPermittedIdentifiers`（`com.hanlin.run`、`com.hanlin.index`）。
- **实时活动（`RunActivityManager`）**：定义 `RunActivityAttributes` 并在响应开始、等待工具审批与结束时更新/关闭 ActivityKit 状态；`AI-HLY-Info.plist` 已开启 `NSSupportsLiveActivities`。
- **锁屏可交互审批通知（`ApprovalNotificationCenter`）**：注册 `HANLIN_TOOL_APPROVAL` 通知类别与「允许 / 拒绝」动作；应用在后台收到非浏览器类工具审批请求时自动发送本地通知，用户点击锁屏动作后直接回传并唤醒挂起的 `ToolExecutionApproval`。
- **跨进程任务投递队列（`HLFoundation.PendingShareTaskStore`）**：提供原子文件队列及 `hanlin://share?id=` 深链接编解码，优先使用 App Group 容器并支持本机回退，供分享扩展、小组件与控制中心向主 App 投递任务；`AI-HLY-Info.plist` 已补充 `hanlin` URL Scheme。
- **面容 ID / 密码锁定（`AppBiometricLock`）**：设置页新增生物识别锁定开关，应用切入后台自动上锁并在返回前台时通过 `LAContext` 解锁。

237 项 `HanlinKit` 包测试、模拟器构建及 18 项 iPhone 17 Pro（iOS 26.5）模拟器宿主测试全部通过（含新增的 `SystemIntegrationTests` 与 `SystemIntegrationHostTests`）。独立 App Extension Target（`ShareExtension` / `HanlinWidgets`）的 Xcode 签名配置、真机灵动岛与锁屏通知实测仍待在带签名配置的真机环境验收。

### M4 分享扩展、小组件、控制中心控件与灵动岛实时活动扩展

- **共享基础层**：`RunActivityAttributes` 迁至 `HLFoundation`，并在 `Packages/HanlinKit/Package.swift` 单独导出 `HLFoundation` 静态库产物，使系统扩展仅链接轻量基础层，不打包 Agent / Pyodide 运行时。
- **`Extensions/ShareExtension/`**：实现 `ShareViewController`（SwiftUI 分享表单，提取系统分享的文本与 URL，写入 `PendingShareTaskStore` 并唤起 `hanlin://share?id=`）；主 App 在 `AI_HLY.swift` 与 `MainTabView.swift` 消费队列并自动创建对话、预填草稿。
- **`Extensions/HanlinWidgets/`**：实现 `HanlinWidgetsBundle`，包含桌面快捷小组件（`HanlinQuickAskWidget`，支持小/中尺寸与快捷深链接）、控制中心控件（`HanlinControlCenterWidget`，`ControlWidget` + `OpenHanlinControlIntent`）及灵动岛与锁屏实时活动界面（`HanlinRunLiveActivity`，`ActivityConfiguration(for: RunActivityAttributes.self)`）。
- **工程与 Liquid Glass 核验**：两个扩展 Target（`ShareExtension.appex`、`HanlinWidgets.appex`）已接入 `AI_HLY.xcodeproj` 并嵌入 `AI_Hanlin.app`；`AI-HLY-Info.plist` 无 `UIDesignRequiresCompatibility` 回退项，自定义毛玻璃容器通过 `GlassView` 在 iOS 26+ 启用 `.glassEffect`。

237 项 `HanlinKit` 包测试、含主 App 与双扩展 Target 的完整模拟器构建及 18 项 iPhone 17 Pro（iOS 26.5）模拟器宿主测试全部通过。至此 M0–M4 规划内的全部模块与工程 Target 均已落地并通过自动化验证；真机签名、App Group 能力开通与真机灵动岛/分享面板体验仍待实机验收。

### M5 自研公式排版 HLMath、移除 LaTeXSwiftUI 与端侧智能 HLLocal

- **自研公式排版（`HLMath`）与彻底移除 `LaTeXSwiftUI`**：新增 `Packages/HanlinKit/Sources/HLMath`（`MathParser`、`MathLayout`、`HLMathView`），基于原生 Swift 与 CoreText/CoreGraphics 排版分式、根号、上下标、大型运算符（行内/展示模式区分）、可伸缩定界符、矩阵/`cases`/`aligned` 环境、重音修饰与希腊/数学符号，无法解析时优雅回退等宽 TeX 源码。`MarkdownLaTeXView` 已切换至 `HLMathView`，工程与 `Package.resolved` 已移除 `LaTeXSwiftUI` 及传递依赖 `MathJaxSwift`、`SwiftDraw`、`swift-html-entities`。至此外部 SPM 依赖已从 13 个精简至仅剩 `LLM.swift`（llama.cpp 封装）。
- **端侧智能模块（`HLLocal`）**：新增 `Packages/HanlinKit/Sources/HLLocal`：
  - `FoundationModelService`：封装 iOS 26+ `FoundationModels`（`SystemLanguageModel` 可用性检测、单次响应与流式生成），旧系统优雅返回不可用。
  - `LocalTextOptimizer`：接入 `SystemOptimizer.autoChatName`，优先调用 Apple 端侧模型生成对话标题（支持无云端 Key 离线使用），不可用时无缝回退云端优化模型；设置页新增「优先使用端侧智能」开关。
  - `OfflineTranslationService`：封装 Apple `Translation` 框架（iOS 18+）语言标签归一化与离线语言包可用性查询。
  - `OfflineSpeechService`：接入 `VoiceInputView`，设备支持时优先开启 `SFSpeechAudioBufferRecognitionRequest.requiresOnDeviceRecognition`。

241 项 `HanlinKit` 包测试（含新增的 `HLMathTests` 与 `HLLocalTests`）、含主 App 与双扩展 Target 的完整模拟器构建及 18 项 iPhone 17 Pro（iOS 26.5）模拟器宿主测试全部通过。真机 Apple Intelligence 实测、超复杂多行公式排版抽样与将 `LLM.swift` 进一步替换为官方 `llama.xcframework` 直封仍待后续按需推进。

### M3 沙箱加固：MCP 代码模式迁移至独立 WebKit Worker 进程

`HLMCP.MCPCodeMode` 由进程内 `JSContext` 升级为独立的 WebKit WebContent 进程 + Web Worker（`WKWebsiteDataStore.nonPersistent()`、`default-src 'none'; connect-src 'none'` 严格断网 CSP），通过 `WKScriptMessageHandlerWithReply` 异步桥接 `await mcp.call(name, args)`，继续保持最多 16 次调用、10 秒超时与 20 KiB 截断落盘。超时或取消时直接调用 `Worker.terminate()` 并销毁 WebView，可强制终止同步死循环（`while (true) {}`）。

241 项 `HanlinKit` 包测试（含 `MCPOAuthAndCodeModeTests` 新增的死循环超时强杀与 `fetch` 断网拦截测试）、完整模拟器构建及 18 项 iPhone 17 Pro（iOS 26.5）模拟器宿主测试全部通过。至此 M3 全部代码执行入口（Python / JS / 技能脚本 / SQLite / MCP 代码模式）均具备完整进程或内存沙箱隔离。
