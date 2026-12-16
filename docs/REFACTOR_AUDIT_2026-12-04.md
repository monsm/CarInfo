# CarInfo / 长安车管家 全维度重构审计（第二轮）

- 审计日期：2026-12-04
- 审计对象：`main` @ `eda5a93`（`fix(test): 修正对比度测试的函数名与断言宏`）
- 上一轮基线：`c10975f`（2026-12-01 18:40），配套文档 `REFACTOR_AUDIT_2026-12-02.md` / `REFACTOR_PLAN_2026-12-02.md`
- 区间：24 个提交，73 个文件，+1681 / −835
- 审计方式：只读静态审计 + 门禁实跑。未修改任何代码文件。
- 路径约定：相对仓库根 `D:\Words\CarInfo`

> ⚠️ **这是一份快照，不是现状。**
> 上面每个数字都是 **2026-12-04** 那天在 `main` @ `eda5a93` 上量的。
> 此后的变更不在本文里 —— 当前实况看 `python scan/scorecard.py --report`，
> 决策看 [`ADR/`](ADR/)。
>
> **2026-12-15 复核补记**（只补「哪些结论已经变了」，不改历史正文）：
>
> | 12-04 的结论 | 12-15 的实况 |
> |---|---|
> | ① 三个源码根 | **已收口为一个**（ADR-0001，`source_roots` = 1） |
> | ② 全局单例 29 | Features/Stores 里 **1 个**（`nosingleton` 棘轮锁着，ADR-0016 收敛掉三个），全仓 **27** |
> | ③ `[String: Any]` 173 → 177 | **170**；其中 `AppStore.swift` 的 15 处此前不在门禁范围里（ADR-0012 已纳入）；14 个 CA* DTO 已迁到 FlexObject（ADR-0017） |
> | ④ token / PIN 进 URL | **仍在**（ADR-0005 待真机抓包确认） |
> | ⑤ 控车三路径 | 已收敛为 `CommandOutcome` 三态（`confirmedSuccess` / `confirmedFailure` / `unconfirmed`），真机语义待验（ADR-0006） |
> | 测试 74 → 88，且只跑在周任务里 | 96 个测试；**per-push 已有 `pure-tests`**（ubuntu，`swift test`，ADR-0004）；全量 App 测试仍每周 |
> | 记分卡 4.4 → 5.2 | **65.06 / 80**（口径经 ADR-0011 诚实化后重算，旧分数与新分数不可直接比） |
>
> **2026-12-16 复核补记**（同口径，只记变化）：
>
> | 12-15 的实况 | 12-16 的实况 |
> |---|---|
> | `[String: Any]` 170 | **168**；Features 里的裸字典收敛完毕（ADR-0019），`features_apiclient` 26 → **0**、`features_appstore` 14 → **6** |
> | 消息领域类型住在 `Features/Trips/MessageFeed.swift` | 搬进 `Models/MessageFeed.swift`（纯领域类型，状态层才能把解码结果交给界面） |
> | 记分卡 65.15 / 80 | **67.13 / 80**（架构分层 7.17 → 8.72） |

## 0. 结论先行

**这一轮修的是“症状里最响的那些”，没修的是“结构里最贵的那些”。**

24 个提交干成了不少实事，而且干得干净：ATS 全局明文开关已删、`PrivacyInfo.xcprivacy` 已补、响应信封从“默认成功”改成“默认失败”、403 不再当断网也不再登出、`saveCache` 的 `lastMissedSources` 从“整块覆盖”改成“按源合并”、消息窗口固定 Asia/Shanghai 且上限 300→2000、图表 LTTB 降采样、`pageDeck` 只构建当前档 ±1、历史持久化挪到后台队列、对比度助手 `onColor` 与 4.5:1 状态色、CI 加了 XcodeGen 哈希校验与周跑单测。这些都不是凑数的提交。

但上一轮点名的**五个结构性问题，五个全在**：

| # | 问题 | 12-02 | 12-04 | 变化 |
|---|---|---|---|---|
| 1 | 三个源码根（`CarKeeper/`、`Design/`、`Services/`） | 存在 | 存在 | 未动 |
| 2 | `static let shared` 全局单例 | 29 | 29 | 持平 |
| 3 | `[String: Any]` 贯穿全栈 | 173 | 177 | **+4，恶化** |
| 4 | token / PIN 进 URL query | 存在 | 存在 | 未动 |
| 5 | 控车三条语义不同的执行路径 | 3 | 3 | 未动 |

而且出现了一个新的、比上面任何一条都更值得警惕的信号：**测试数量涨了（74→88），但测试跑在周任务里，而风险最高的代码（token 刷新、命令状态机、缓存合并）一个特征测试都没有。** 安全网变宽了，没有变深。

记分卡从 **4.4 → 5.2**。涨的 0.8 分几乎全在“数据层与网络”和“测试与 CI”的局部修补上；架构分层与状态管理两栏原地不动。

**一句话**：项目已经证明自己能做精致的局部改进（对比度、降采样、信封语义、哈希校验），还没证明自己能做一次“删掉一个全局单例、把一条依赖方向掰正”的结构性改动。下一阶段的价值全部在后者。

审计限制（沿用上轮，且本轮确认）：

1. 本机无 Swift/Xcode 工具链，无法编译、无法跑模拟器、无法实测启动/帧率/能耗。所有性能结论来自静态路径。
2. 本机无 `gh`，无法核实 Actions 实际通过率；只能确认 workflow 定义本身正确。
3. 可访问性结论来自修饰符与布局代码，不是 VoiceOver 实机走查。
4. 本轮新增限制：`docs/` 目录**未纳入 git**（`git status` 显示 `?? docs/`），这意味着这份审计文档本身在一次干净 clone 后会消失——见 §4.6。

## 1. 与 12-02 的差分：修了什么、没修什么

### 1.1 已修复（本轮确认，附证据）

| 项 | 12-02 状态 | 12-04 状态 | 证据 |
|---|---|---|---|
| ATS 全局明文 | `NSAllowsArbitraryLoads: true` | 已删除，全部端点 HTTPS | `project.yml:107` 注释确认 2026-12-02 删除；`Info.plist` 无 ATS 段 |
| 隐私清单 | 缺失 | 已存在，声明 required-reason API | `CarKeeper/Resources/PrivacyInfo.xcprivacy`，`project.yml:53` 已纳入 sources |
| 信封默认成功 | 无 `Success`/`Code` 时 `ok = true` | 无两者时 `ok = false` | `API.swift:186-196`，注释标注 NET-2 |
| 403 语义 | 计入“缺源”→误判断网 | 403 从 `lastMissedSources` 移除，不算缺源 | `AppStore.saveCache` 内 `forbidden.contains(source) → missed.remove(source)` |
| 局部刷新抹掉全局失败 | `lastMissedSources` 按本次 patch 覆盖 | 改为按源合并 | 同上，注释标注 NET-9 |
| 切车竞态下的失败丢失 | stale patch 整块丢弃 | stale 时只合并 nil 源，保留失败事实 | `AppStore.saveCache` generation 分支 |
| 消息窗口时区 | 本地时区格式化 | 固定 Asia/Shanghai | `158be19` |
| 消息上限 | 300（30 天事件被截断） | 2000 | `API.swift:513` |
| 图表降采样 | 无 | LTTB | `8c5ddac` |
| 地图页构建范围 | 全档构建 | 当前档 ±1 | `28a7f1c` |
| 历史持久化线程 | 主线程 | 后台队列 | `e6b9c6f` |
| 对比度 | 状态色未保证 | `onColor` 助手 + 4.5:1 + 测试 | `81db412`、`eda5a93` |
| XcodeGen 完整性 | 直接解压 | SHA256 校验后安装 | `ios-build.yml` |
| 构建号 | 未写入包 | 打包前写 `CFBundleVersion`，打包后校验 | `ios-build.yml` 打包步 |
| `SWIFT_VERSION` | XcodeGen 隐式 | 显式 `5.0` | `project.yml:9` |
| 单测接入 CI | 完全没有 | 周任务真跑 `xcodebuild test` + 上传 xcresult | `ios-build.yml` `unit-tests` job |
| 每推编译测试 | 无 | `build-for-testing` | `ios-build.yml` |
| `plistdrift` 门禁 | 无 | 新增，校验 project.yml 与入库 Info.plist 一致 | `scan/plistdrift.py` |

### 1.2 未修复（本轮逐条复核）

| 项 | 证据（当前行号） |
|---|---|
| token 仍在 URL | `Services/API.swift:425` `URLQueryItem(name: "token", ...)`；`:604` `url += "&token=\(...)"` |
| PIN 仍在 query | `Services/API.swift:748` `["pin": pin, "cmd": cmd, "carId": carId, ...]` |
| 三条控车路径 | `CommandCenter.swift:95`（轮询确认）、`ControlStore.swift:47`（受理即成功，`confirmed: false`）、`SiriShortcuts.swift:119`（直连 APIClient） |
| 三个源码根 | `project.yml:18-20` 仍声明 `CarKeeper/`、`Design`、`Services` |
| 29 个单例 | 全仓 `static let shared` 29 处，与基线持平 |
| Features 直连数据层 | `AppStore.shared` 36 处、`APIClient.shared` 17 处（10 个文件）、`UserDefaults` 16 处 |
| 页面级 `saveCache` 旁路 | 11 处：`ChargeView:543/545`、`ControlView:359`、`CommandCenter:219`、`HealthDataView:524`、`RawDataSection:298/302/306/310/314`、`MessagesSection:429`、`VehicleTelemetryView:149` |
| Splash 硬 sleep | `CarKeeperApp.swift:114` `Task.sleep(nanoseconds: 1_500_000_000)` |
| 照片 base64 进 UserDefaults | `VehicleView.swift:62`（`base64EncodedString`）、`:338/:343`（`UserDefaults` 读写） |
| 无 `AppEnvironment` / `CommandService` / `PollingPolicy` | 全仓 grep 零命中 |
| 无本地化 | `NSLocalizedString`/`LocalizedStringKey` 0 处；内联中文 `Text("…")` 150 处 |
| 无结构化日志 | `os.Logger` 0 处；`NSLog` 11 处；`print` 0 处 |
| `@unchecked Sendable` | 5 处：`AppStore.swift`、`CarKeeperApp.swift`、`Services/API.swift`、`Services/RawLogStore.swift`、`Services/WallpaperService.swift` |
| 大文件未拆 | `API.swift` 902、`NetworkContracts.swift` 735、`AppStore.swift` 596、`ChargeView` 556、`HealthDataView` 535、`TripsEventsView` 521、`MapSpineView` 502、`LoginView` 501、`VehicleView` 493 |
| 文档未归档 | 历史文档 16,362 行，无索引；`docs/` 未跟踪；根 `README.md` 11 字节 |
| SwiftLint 未接入 | `.swiftlint.yml` 644 行；CI 只跑 `lintcfg.py`（查配置与文件树一致），**不跑 swiftlint 本身** |

### 1.3 恶化项

**`[String: Any]` 从 173 涨到 177（+4）。** 按目录分布：Features 24（与上轮持平）、Models 68、Stores 10、内层 Services 37、AppStore 10、顶层 Services 13、Design 0。增长集中在 Models 与 Services——新加的契约与网络逻辑继续用字典承载。这不是某个人写错了，而是**没有门禁拦它**：`scan/` 里没有任何一条规则禁止新增 `[String: Any]`。

## 2. 八维度记分卡（第二轮）

| # | 维度 | 12-02 | 12-04 | 依据 |
|---|---|---|---|---|
| 1 | 架构分层 | 4 | **4** | 三个根、36 处 `AppStore.shared`、Models 反向读 coordinator 的 `caches`；子 Store 拆分是真的，但只完成“搬家” |
| 2 | 状态管理 | 3 | **4** | 6 个子 Store + `fetchGeneration` 竞态守卫 + 按源合并；但 29 单例、两套观察机制（`@Observable` 与 `ObservableObject`）、`caches` 平行状态仍在 |
| 3 | 数据层与网络 | 4 | **5** | ATS/隐私清单/信封失败关闭/403 语义/消息上限都对；但 token、PIN 仍在 URL，DTO 边界不存在 |
| 4 | UI 与设计一致性 | 7 | **7.5** | `onColor`、状态色 4.5:1、对比度测试；但 18 个 Feature 文件零 a11y，150 处内联中文 |
| 5 | 性能 | 4 | **4.5** | LTTB、`pageDeck ±1`、`ciPick` 快路径、后台持久化；但 1.5s 硬 sleep、无 PollingPolicy、30 天全量主路径 |
| 6 | 可访问性 | 5 | **6** | 155 个 a11y 修饰符、翻面卡按可见面暴露、换档播报；但 18/50 文件为零，73 处固定高度 |
| 7 | 测试与 CI | 3 | **4.5** | 88 测试/18 类、周跑真测、每推编译测试、哈希校验；但零 Store/网络特征测试，周跑意味着坏测试可躺一周 |
| 8 | 工程化配置 | 5 | **6** | ATS/隐私/plistdrift/SWIFT_VERSION/构建号；但 3 个根、文档未归档、`docs/` 未跟踪、SwiftLint 形同虚设 |

**总分：5.2 / 10（上轮 4.4）。**

分数说明：这不是“代码质量分”，是“距离同类高质量 iOS 应用天花板的距离分”。5.2 意味着**局部工艺已经中上，结构性工程还是中下**。

## 3. 五个结构性问题的深挖

这一节不重复上轮的现象描述，只写“现在长什么样、为什么它没被修掉、正确的修法是什么”。

### 3.1 三个源码根：为什么它是最便宜的一刀，却没人砍

**现状**：`project.yml:18-20` 三个 source path。`CarKeeper/CarKeeper/`（107 文件 / 21,109 行）、`CarKeeper/Design/Charts.swift`（241 行）、`CarKeeper/Services/`（15 文件 / 1,648 行）。

**为什么没修**：搬家会一次性改动 16 个文件的路径，CI 上任何路径相关的东西（`scan/paths.py`、`_roots.py`、`.swiftlint.yml` 的 excluded、XcodeGen 的 sources）都要同步改。它“看起来风险大、收益小”——收益只是少两个目录。

**真实收益被低估了**：这三个根的存在，让后面所有门禁都必须在三条路径上分别写规则。`scan/nodirectdata.py` 要同时覆盖 `CarKeeper/CarKeeper/Features` 与顶层 `Services`；`scan/notypedict.py` 要区分“顶层 Services 里的字典是 Data 层允许的”还是“Features 里的字典不允许”。**三个根是门禁复杂度的乘数。** 先合并根，后面每一条新门禁都只需要写一份。

**修法**：`git mv CarKeeper/Services/*.swift CarKeeper/CarKeeper/Services/`、`git mv CarKeeper/Design/Charts.swift CarKeeper/CarKeeper/Design/`，`project.yml` 只留 `- path: CarKeeper/`。同步改三处：`.swiftlint.yml` 的 excluded、`scan/_roots.py` 的根列表、`scan/paths.py` 的期望路径。**不改任何类型、不改任何一行逻辑。** 一个提交，纯路径。

### 3.2 29 个单例：真正的病根是“没有组合根”，不是“单例多”

**现状**：29 个 `static let shared`。其中 `AppStore`、`NavState`、`APIClient`、`CommandCenter`、`NotificationPresenter`（一个文件里两个）是真正的状态持有者；其余 20 多个是无状态工具（`DateText`、`MemoryMonitor`、`CarRig`）。

**上轮的诊断不够准**。上轮说“29 个单例是问题”，但 `DateText.shared` 这种无状态格式化器根本不是问题——它没有状态可泄漏，没有生命周期要管。**真正的问题是 5 个有状态的单例构成了一个隐式的、不可注入的全局图**：

```
AppStore.shared ──┬─→ vehicle/charge/control/location/trip/health (6 子 Store，构造在 AppStore 里)
                  ├─→ APIClient.shared (在 gather 里直接调用)
                  └─→ TokenStore (静态方法，钥匙串)
NavState.shared ──→ 与 AppStore 平行，无人注入
CommandCenter.shared ──→ private let store = AppStore.shared (第二份会话状态引用)
```

`CommandCenter` 是新增的观察点：它自己是 `ObservableObject` + `static let shared`，内部又持有 `private let store = AppStore.shared`。**这等于给 `AppStore` 开了第二个全局访问口**，而且是 `ObservableObject` 老机制——与子 Store 的 `@Observable` 新机制并存。同一个 `busy` 状态，`CommandCenter` 用 `@Published` 广播，`ControlStore.commandHistory` 用 `@Observable` 广播，视图要在两套机制之间切换。

**为什么没修**：改组合根会动到每一个 Feature 的构造路径，而且没有编译器帮忙——删掉 `static let shared` 后，36 处 `AppStore.shared` 会全部编译失败，但**本地没有编译器**，只能靠 CI 一轮轮试。这是真实阻力，不是懒惰。

**修法（分三步，每步 CI 可验证）**：

1. **先建组合根，不删单例**。`AppEnvironment` 持有 `AppStore`、`NavState`、`APIClient`，在 `CarKeeperApp.init` 构造一次，`.environment(...)` 注入。此时 `static let shared` 仍然存在，只是**新代码不再用它**。这一步零风险，CI 必绿。
2. **加门禁，锁死新增**。`scan/nosingleton.py`：`Features/` 与 `Stores/` 下新增 `static let shared` 一律报错，白名单只允许 `App/`（组合根）与无状态工具（`enum` + `static func`）。**存量 29 处进基线白名单**——门禁只拦增量，不要求一次性清完。
3. **按 Feature 逐个迁移**，每迁一个 Feature 删一处 `AppStore.shared`，白名单同步收缩。`ChargeView` 先迁（它已经自己调 `api.getCharge`，最容易改成注入）。

**关键设计**：门禁用“基线白名单 + 只增不减”模式。`scan/baseline/nosingleton.txt` 记录当前 29 个位置；新增即红；删掉一个就从白名单删一行。这样债务只降不升，且每一步都可回滚。

### 3.3 `[String: Any]` 177 处：不要换成严格 Decodable，要换成“容错 Decodable”

**这是本轮最重要的一条纠正。** 上轮说“字典是问题，应该类型化”，但没写清楚**怎么类型化**。如果照字面理解成“全部改成 `Codable` 严格解码”，这个项目会立刻崩——因为真实后端有大小写混用（`Code`/`code`、`Data`/`data`）、同字段时而字符串时而数字（`"2000"` vs `2000`）、信封多套包装。严格解码会在每一个真实响应的边界上抛错。

**现状的容错层其实已经写好了，只是位置不对**：`Models/ApiModels.swift` 的 `ciPick` / `ciString` / `ciNumber` / `ciNumberInt` / `ciBool` / `ciArray`（`:4-61`）就是一套成熟的容错取值器。问题是它们作用在 `[String: Any]` 上，所以容错能力只能停留在“取值”这一步，无法向上传递类型。

**正确的修法：把这套容错语义下沉到一个 `Decodable` 容器里，让边界仍然是类型化的。**

```swift
struct LosslessString: Decodable {
    let value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s; return }
        if let i = try? c.decode(Int.self) { value = String(i); return }
        if let d = try? c.decode(Double.self) { value = String(d); return }
        if let b = try? c.decode(Bool.self) { value = b ? "1" : "0"; return }
        throw DecodingError.typeMismatch(...)
    }
}

struct FlexKeyedContainer<K: CodingKey>: Decodable {
    // 按候选键名列表依次尝试，等价于 ciPick 的多别名语义
}
```

然后 `CAControlStatus` 这类类型从 `init?(dict: [String: Any])` 改成 `init(from decoder: Decoder)`，字段用 `LosslessString` / `FlexInt` 等包装。`APIClient` 的返回类型从 `[String: Any]?` 变成 `DTO?`，Repository 映射成 Domain。

**为什么这样可以渐进**：`NetworkContracts.swift` 735 行里已经有一半字段文档和容错解析，改造是“把 `ciString(dict, ["A","B"])` 换成 `FlexString(keys: ["A","B"])`”，机械但可验证。每改一个 DTO，就删掉一批 `[String: Any]`。

**门禁**：`scan/notypedict.py`，规则是“`Domain/`、`Stores/`、`Features/` 下出现 `[String: Any]` 即报错，`Data/` 与 `RawPayload` 白名单”。存量 24（Features）+10（Stores）进基线，随迁移收缩。Models 的 68 处随 DTO 改造自然下降，不单独设门禁——**先拦住 Features 和 Stores，这是“视图直接摸字典”的那部分，危害最大**。

### 3.4 token / PIN 进 URL：这不是“要不要改”的问题，是“能不能验证”的问题

**现状**：`API.swift:425` 把 token 放进 `URLQueryItem`；`:604` 消息 URL 直接拼 `token=`；`:748` 控车把 `pin`、`cmd`、`carId` 全放进 query。同时 `request()` 已经设置了 `Authorization: Bearer`（`:228-230`）——**token 在 header 和 URL 里各有一份**。

**上轮把这件事挂在“需要服务端支持 header token”上，这是对风险的误判。** 真正的风险不在“服务端接不接受”，而在**URL 会进日志**：崩溃报告、代理、服务端访问日志、`NSLog`（当前 11 处）都可能记录完整 URL。PIN 是 6 位数字，泄露即控车权限。

**修法必须分两层，第一层今天就能做，不需要任何服务端配合**：

1. **Transport 层禁止 URL 进日志**。`API.swift` 里所有 `NSLog`/错误文案只输出 `method + path（去掉 query） + status + duration`。这一层是纯客户端，CI 可验证（加测试：构造带 token 的 URL，断言日志里不含 token）。
2. **PIN 改 POST body**。控车接口本来就是 POST；把 `pin` 从 query 挪到 body 字段，服务端大概率直接兼容（body 里多一个字段不影响既有解析）。**先在一个测试设备上抓包验证，验证通过再改代码**——这是唯一需要外部验证的一步，但它是“加一个字段”不是“改协议”，风险很低。
3. **token 移出 URL 只在确认服务端接受 header 后做**。若服务端只认 query token，则保留，但必须满足第 1 条（URL 不进日志）并写进 ADR 作为已知例外。

**验收**：新增测试 `testNoCredentialsInLogOutput`——构造含 token/PIN 的请求，断言日志输出不含两者。这条测试比任何文档都有效，因为它会红。

### 3.5 三条控车路径：语义分歧比“路径数量”更严重

**现状**（本轮核实的具体差异，比上轮更细）：

| 路径 | 入口 | 成功判定 | 轮询 | pending 持久化 | 历史写入 |
|---|---|---|---|---|---|
| A | `CommandCenter.send`（`:95`） | 车端终态（`CmdFinishTime` 或 `controlOutcome`） | 5s×12 | 是（`pendingKey`） | 是（`confirmed: true`） |
| B | `ControlStore.sendControlCommand`（`:47`） | 服务端受理（HTTP 不抛错即 `success: true`） | 否 | 否 | 是（`confirmed: false`） |
| C | `SiriShortcuts.send`（`:119`） | 服务端受理 | 否 | 否 | 是（`confirmed` 默认 true） |

**新发现（上轮没写）**：路径 C 在 `addCommandHistory` 时**没有传 `confirmed`，用的是默认值 `true`**——也就是说，一条只被服务端受理、从未确认车端执行的 Siri 指令，在历史里被记成“已确认”。这比“三条路径”更糟：它是**同一份历史里存在互相矛盾的成功口径**。

另外，路径 C 不写 pending：一条 Siri 指令在 App 被杀后**不可恢复**；路径 A 的同一指令**可恢复**。用户视角是“同样一句话，有时能补查，有时不能”。

**修法**：`CommandService` 状态机（上轮已给出 `CommandState` 枚举，本轮补上落地顺序）：

```swift
enum CommandState: Equatable {
    case idle
    case sending(CommandIntent)
    case accepted(taskId: String)          // 服务端受理
    case polling(taskId: String, attempt: Int)
    case confirmed(CommandResult)          // 车端终态成功
    case failed(CommandResult)
    case timedOut(CommandResult)
}
```

**分三步落地，每步行为可验证**：

1. **先统一“受理即成功”的语义**。路径 B 和 C 都改成 `confirmed: false`，并把 `commandHistory` 的成功率口径改成“已确认率”与“已受理率”两个数。这一步不改架构，只改口径，立刻消除矛盾。
2. **把路径 C 收进 `CommandCenter.send`**。Siri 不再直连 `APIClient`，改为调用 `CommandCenter` 的同一个 `send`。这一步让 Siri 指令也能 pending 恢复。
3. **把路径 B 收进 `CommandCenter`**。`ControlStore.sendControlCommand` 删除，`ControlView:311`、`MapQuickCommandMenu:72` 改调 `CommandCenter`。此时三条路径合一。

**顺序很重要**：先改语义（1），再合并入口（2、3）。如果先合并入口再改语义，会把“受理即成功”的错误口径扩散到所有入口。

## 4. 本轮新发现的问题（12-02 未覆盖）

### 4.1 测试在，但不在关键路径上

88 个测试、18 个类，全部是纯函数（`APIClient.messageWindows`、`mergeMessages`、`decodeEnvelope`、`DriveScore`、`MapSpine` 等）。**风险最高的三类代码零覆盖**：token 刷新与过期、命令状态机、`saveCache` 合并。而这恰恰是 24 个提交里改动最频繁的部分。

更关键的是**执行时机**：`unit-tests` job 只在 `schedule`（周一 03:00 UTC）与 `workflow_dispatch` 触发，per-push 只做 `build-for-testing`（编译测试但不运行）。**一个破坏测试的提交，可以在 main 上躺一整周。** 安全网从“没有”变成了“有但延迟一周”，对回归的拦截力接近于零。

**修法**：不要求每次 push 跑全量（macOS 额度确实是 10 倍计费）。折中方案：per-push 跑**最快的子集**（Domain 纯函数测试，无模拟器依赖，可在同一 macOS job 里 `xcodebuild test -only-testing:CarKeeperTests/PureHelpersTests` 之类），周任务跑全量。或者把纯函数测试抽成 Swift Package，在 ubuntu job 上用 `swift test` 跑——零 macOS 成本，秒级反馈。**后者更值得做**，因为 88 个测试里绝大部分只依赖 Foundation。

### 4.2 `AppStore.caches` 是 Models 反向依赖 coordinator 的通道

`AppStore.swift` 的 `caches` 是计算属性，把 6 个子 Store 的原始缓存重新拼成 `[String: Any?]`。注释写明它只为 3 类读者存在：`RawDataSection`（调试转储）和 Models 里的纯函数 `VM.energy` / `AN.summarize` / `VM.driveStatus` 等。

问题在于**依赖方向**：Models 是内层，`AppStore` 是外层，但 Models 的纯函数需要读外层拼出来的字典。这让“Models 只依赖 Foundation”这条规则事实上不成立——它依赖了一个由 AppStore 构造的字典形状。

**修法**：把 `VM.energy` 等函数的签名从 `([String: Any?])` 改成接收具体的 Domain 类型（`ChargeInfo`、`ControlStatus`）。调用点（`ChargeView`、`ControlView`）从 Store 读类型化属性再传入。这一步与 §3.3 的 DTO 改造同向，可一起做。`RawDataSection` 是调试页面，允许保留字典，但改成直接读子 Store 的 `rawCache`，不走 `caches`。

### 4.3 `scaledSize` 的 1.3x 上限是一把双刃剑

`Design/Tokens.swift:287-290`：`scaledSize` 用 `UIFontMetrics` 缩放后 `min(max(scaled, base), base * maxScale)`，`maxScale` 默认 1.3。`data`/`dataSmall` 用 1.2。注释说明这是为了防止固定尺寸圆形/卡片裁切。

**这是有意识的设计取舍，不是 bug**——但它意味着**App 在系统字体调到 XXXL 时，文字不会真的放大到 XXXL**。对可访问性而言，“不裁切”和“尊重用户字号”是两个目标，当前选择了前者。这必须写进 ADR，并且**在 a11y 走查时明确：哪些页面允许裁切（接受上限），哪些必须重排（不能靠上限掩盖）**。否则“XXXL 无裁切”这个验收标准会被上限本身“作弊”通过。

### 4.4 `messageCap` 300→2000 的代价没有配平

上限提高解决了“30 天事件被截断导致点火/熄火配对断裂”，这是对的。但 `getMessages` 的抓取是 `pages ≤ 10` × `limit=2000`，最坏情况单次 30 天同步拉 2 万条事件。配合 `RefreshLoop` 的 `heavy: 300`（每 5 分钟一次重载），**这是每 5 分钟一次最多 2 万条的内存与解析压力**。上轮把“30 天全量”列为性能问题，这轮的上限调整**加重了它**。

**修法**：这正是 `PollingPolicy` + 增量同步要解决的。首次同步 7 天，之后用 `startTime=lastSync` 只拉增量；`messageCap` 保留 2000 作为**本地保留上限**（防止历史无限增长），而不是单次抓取上限。本地持久化消息（`TripStore` 已有 `messagesCache`），重启后从本地恢复再增量补齐。

### 4.5 本地化配置“开着但没用”

`project.yml:10` 设了 `SWIFT_EMIT_LOC_STRINGS: 'YES'`，会生成 String Catalog 的键，但全仓 0 处 `LocalizedStringKey` / `NSLocalizedString`，150 处内联中文 `Text("…")`。这意味着**构建产物里有一份空的字符串目录**，而所有文案硬编码在视图里。

这不影响当前侧载使用，但它是“将来要做多语言时的一次性大改”的种子。**不需要现在做本地化**，但应该做一个决定：要么删掉 `SWIFT_EMIT_LOC_STRINGS`（承认不做多语言），要么把 8 个关键页面的文案抽到 `Localizable.xcstrings`（为将来留路）。二选一，写进 ADR。

### 4.6 `docs/` 未纳入 git——审计文档本身会丢

`git status` 显示 `?? docs/`。上一轮的两份文档（审计 + 计划）和本轮这份，**全部未跟踪**。一次干净 clone 后，这个项目会失去它全部的架构决策记录。

这是流程问题，不是代码问题，但优先级很高：**它让“把决策写进 docs 而不是代码注释”这条项目约定失效**。修法：`git add docs/`，并在 `paths-ignore` 里不要忽略 `docs/`（当前确实没忽略，但也没提交）。

### 4.7 TokenStore 的钥匙串等级与隐私页声明不一致

`API.swift:56`：`kSecAttrAccessibleAfterFirstUnlock`（设备首次解锁后即可读，锁屏状态也能读）。`PinStore.swift:19`：`WhenUnlockedThisDeviceOnly`（更严格）。而 `PrivacyDashboardView.swift:34` 把“登录凭证”标成“生物识别保护”。

**声明与实现不符**。登录凭证并没有生物识别绑定，只是存在钥匙串里。这既是安全问题（锁屏状态下 token 可读），也是信任问题（隐私页说了没做到的事）。修法二选一：把 `TokenStore` 升到 `WhenUnlockedThisDeviceOnly`（更安全，但后台刷新 token 会受限，需要验证刷新时机），或把隐私页文案改成“钥匙串存储”（诚实但降级）。**建议先改文案，再评估升级**——因为后台刷新确实可能需要在锁屏时读 token，贸然升级会导致刷新失败。

## 5. 值得保留的资产（本轮确认仍然成立）

1. **设计令牌与 16 个 DS 组件**：`Tokens.swift` 391 行，语义色/字体/间距/圆角/动效，深浅色与 Reduce Motion。
2. **35 条自制静态门禁**：`scan/` 39 个 py，`scan/all.py` 全绿。`_roots.py`、`paths.py`、`design.py`、`keys.py`、`oneentry.py`、`traps.py`、`localstore.py`、`plistdrift.py` 都是真资产。
3. **容错取值器**：`ciPick`/`ciString`/`ciNumber`/`ciBool`/`ciArray`（`ApiModels.swift:4-61`）是 DTO 改造的现成语义来源。
4. **网络韧性**：`Retrier` 指数退避、`AtomicTaskHolder` 并发合并、`invalidationLock` 重复登出保护、`fetchGeneration` 切车竞态。
5. **安全存储**：`PinStore` 的 `WhenUnlockedThisDeviceOnly`、`TokenStore` 的钥匙串迁移与日志脱敏。
6. **88 个纯函数测试**：领域层的种子，迁移时保留并扩展。
7. **产品知识**：`API-FIELD-MAP.md`（1,062 行）、`DESIGN-SPEC.md`、`HANDOFF.md` §6 的键归属表（被 `localstore.py` 当作唯一真值）。

## 6. 更新后的分批计划

上轮的 7 批（0-6）方向仍然正确。本轮不改方向，改**顺序与验收口径**——因为 24 个提交已经完成了其中一部分，且暴露了“只修症状”的倾向。

### 6.1 批次状态

| 批次 | 上轮目标 | 当前完成度 | 剩余 |
|---|---|---|---|
| 0 | 基线冻结 + 安全网 | **60%** | 特征测试（Store/API）缺失；基线标签未知 |
| 1 | 源码根收口 | **0%** | 全部 |
| 2 | 数据边界与网络安全 | **45%** | token/PIN 出 URL、DTO、增量同步、结构化日志 |
| 3 | 状态边界与唯一命令路径 | **30%** | AppEnvironment、CommandService、PreferencesStore、FileStore |
| 4 | Feature 拆分 | **0%** | 6 个大文件 |
| 5 | 设计/无障碍/性能 | **35%** | Splash、照片文件化、PollingPolicy、18 个零 a11y 文件 |
| 6 | CI/文档/清理 | **40%** | 文档归档、`docs/` 入库、SwiftLint 决策、测试进关键路径 |

### 6.2 重排后的执行顺序

关键变化：**把“门禁棘轮”提到最前**。理由是本轮证明了“靠自觉”不成立——`[String: Any]` 在 24 个提交里涨了 4 处，因为没有任何东西拦它。先上闸门，再烧债务。

**第一批（1 周）：棘轮 + 止血**

1. `git add docs/`，把本轮审计与后续 ADR 纳入版本控制。
2. 三条新门禁，全部用“基线白名单 + 只增不减”模式：
   - `scan/nosingleton.py`：`Features/`、`Stores/` 禁新增 `static let shared`（白名单 29 处）。
   - `scan/nodirectdata.py`：`Features/` 禁 `APIClient`、`UserDefaults`、`AppStore.shared`（白名单 36+17+16 处）。
   - `scan/notypedict.py`：`Features/`、`Stores/` 禁 `[String: Any]`（白名单 24+10 处）。
3. `Transport` 层禁 URL 进日志 + `testNoCredentialsInLogOutput`。
4. 纯函数测试抽成 Swift Package，在 ubuntu job 上 `swift test`，per-push 跑（§4.1）。

**验收**：三条门禁全绿且能拦住一次人为新增；`testNoCredentialsInLogOutput` 存在且能红；per-push 有测试在跑。

**第二批（3 天）：源码根收口（批次 1 原样）**

纯 `git mv`，不改逻辑。同步 `.swiftlint.yml`、`scan/_roots.py`、`scan/paths.py`。

**验收**：`project.yml` 只剩一个 source path；35 条门禁仍全绿；CI 编译通过。

**第三批（1.5 周）：数据边界**

1. PIN 改 POST body（先抓包验证）。
2. token 移出 URL（确认服务端接受后）或保留 + ADR 记录例外。
3. `LosslessString` / `FlexKeyedContainer` 容器，`CACar`/`CAControlStatus`/`CAChargeInfo` 先改三个。
4. `APIClient` 对应方法返回 DTO；Repository 映射。
5. `AppStore.caches` 退化为调试专用，Models 纯函数改签名（§4.2）。

**验收**：`notypedict` 白名单从 34 收缩到 ≤10；三个 DTO 有解码测试（含大小写混用、数字/字符串混用）。

**第四批（1.5 周）：状态边界 + 唯一命令路径**

1. 控车语义先统一（路径 B/C 改 `confirmed: false`）。
2. Siri 收进 `CommandCenter`；`ControlStore.sendControlCommand` 删除。
3. `AppEnvironment` 组合根，注入 `AppStore`/`NavState`/`APIClient`。
4. `PreferencesStore`（UserDefaults 唯一入口）、`FileStore`（照片）、`HistoryStore`（SOC/功率历史）。

**验收**：控车只有一个历史写入点；`nosingleton` 白名单开始收缩；照片不再进 UserDefaults。

**第五批（2 周）：Feature 拆分**

6 个 >490 行的视图拆到 ≤400。按 `ChargeView` → `HealthDataView` → `TripsEventsView` → `MapSpineView` → `LoginView` → `VehicleView` 顺序，每次拆一个，单独提交。

**验收**：`scan` 里加一条“Feature 视图 ≤400 行”的规则（上轮红线已有，但无门禁）。

**第六批（1 周）：设计/无障碍/性能收尾**

1. Splash 1.5s → 0.6s 且与 bootstrap 并行。
2. `PollingPolicy` 独立类型 + 测试；接 `RefreshLoop`。
3. 消息增量同步（首次 7 天，之后 `startTime=lastSync`）。
4. 18 个零 a11y 文件补关键路径；写 ADR 说明 `scaledSize` 上限的取舍（§4.3）。

**第七批（3 天）：CI/文档/清理**

1. 历史文档归档到 `docs/archive/`，建 `docs/README.md` 索引与 `docs/ADR/`。
2. SwiftLint 决策：接入 CI 或删除 `.swiftlint.yml`（当前 644 行配置没人跑）。
3. 根 `README.md` 从 11 字节补成真正的入口。

## 7. 待拍板决策（更新）

上轮 6 项，本轮已由代码确认 2 项，剩余 4 项：

| # | 决策 | 状态 | 说明 |
|---|---|---|---|
| 6.1 | CI 测试预算 | **待定** | 建议：纯函数测试上 ubuntu（零成本），全量周跑（现状） |
| 6.2 | 服务端契约（token header / PIN body） | **待定** | 需一次抓包验证；PIN 改 body 风险低，建议先做 |
| 6.3 | iPad | **已决**：iPhone-only | `TARGETED_DEVICE_FAMILY=1`，`project.yml:128` |
| 6.4 | iOS 最低版本 | **已决**：26.0 | `project.yml:4` |
| 6.5 | 控车“成功”定义 | **待定** | 建议 C：两态展示“已提交/已确认”，且先统一 `confirmed` 口径 |
| 6.6 | 数据迁移 + 文档清理 | **待定** | 建议 A：一次性迁移 + 保留旧数据一个版本 |

新增一项：

| # | 决策 | 说明 |
|---|---|---|
| 6.7 | 本地化 | 删 `SWIFT_EMIT_LOC_STRINGS`（承认不做）还是抽 8 页文案（留路）？二选一写 ADR |

## 8. 度量目标（修订）

| 指标 | 12-02 | 12-04 实测 | 目标 |
|---|---|---|---|
| `static let shared` | 29 | 29 | Features/Stores 中 0（增量门禁先拦） |
| Features → `AppStore.shared` | 36 | 36 | 0 |
| Features → `APIClient.shared` | 17 | 17 | 0 |
| Features → `UserDefaults` | 6 | 16 | 0 |
| `[String: Any]` 总数 | 173 | 177 | Features/Stores 中 0 |
| 控车路径 | 3 | 3 | 1 |
| 测试数 | 74 | 88 | ≥200，且 per-push 有子集在跑 |
| Store/网络特征测试 | 0 | 0 | 覆盖登出/切车/401/命令超时/局部刷新 |
| 源码根 | 3 | 3 | 1 |
| 最大 Feature 文件 | 555 | 556 | ≤400 |
| Splash | 1.5s | 1.5s | ≤0.6s 且并行 |
| 零 a11y 的 Feature 文件 | — | 18 | 0 |
| 结构化日志 | 无 | 无（NSLog 11） | `os.Logger`，URL 不进日志 |
| CI 总时长 | — | 未实测 | ≤15 分钟 |

## 9. 风险

| 风险 | 概率 | 影响 | 应对 |
|---|---|---|---|
| 新门禁白名单维护成本高 | 中 | 拖慢改动 | 白名单只记录位置不记录原因；每批收缩一次 |
| 本地无编译器，改组合根靠 CI 试错 | 高 | 迭代慢 | 分步小提交；每步 CI 必绿再下一步 |
| 服务端拒绝 PIN 进 body | 低 | 安全整改退回 | 先抓包；不接受则保留 query + 禁日志 + ADR |
| 照片迁移丢用户数据 | 低 | 高 | 双写一个版本；旧数据只读兜底；可回滚 |
| `scaledSize` 上限被当成 a11y 达标 | 中 | 验收失真 | ADR 写明取舍；走查区分“允许裁切”与“必须重排” |
| 周跑测试掩盖回归 | 高 | 回归躺一周 | 纯函数测试上 ubuntu per-push（本批第 1 项） |
| 文档继续留在 `docs/` 未跟踪 | 高 | 决策记录丢失 | 第一批第一件事：`git add docs/` |

## 10. 结论

24 个提交证明了这个项目**能做深**：信封语义、403 归类、按源合并、时区口径、LTTB、对比度，每一项都是有人认真想过才写的。这些不是“表面功夫”。

但本轮也证明了一件事：**在没有任何门禁的地方，债务只会增长**。`[String: Any]` 涨了 4 处，`UserDefaults` 在 Features 里从 6 涨到 16，三条控车路径一条没合——不是因为没人看见，而是因为**没有东西在提交时说不**。

所以下一阶段的重点不是“再修一批症状”，而是：

1. **先上棘轮**（三条门禁 + 基线白名单），让债务只降不升。
2. **再做三件结构性的事**：合并源码根（1 天）、DTO 边界（1.5 周）、唯一命令路径（1.5 周）。
3. **最后收尾**：Feature 拆分、a11y、性能。

记分卡从 4.4 到 5.2 用了 24 个提交；从 5.2 到 7 需要的是**删掉单例、掰正依赖方向、合并路径**——每一件都不产生新功能，但每一件都让后面的功能变便宜。

如果只能做一件事：**先 `git add docs/`，再写三条门禁。** 因为这两个动作加起来不到一天，却决定了后面所有工作会不会被下一轮 24 个提交悄悄抵消。
