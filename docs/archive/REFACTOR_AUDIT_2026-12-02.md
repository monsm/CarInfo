> 已归档：本文已被 `docs/REFACTOR_AUDIT_2026-12-04.md`（第二轮审计）取代；保留作时间线记录。

# CarInfo / 长安车管家 全维度重构审计

- 审计日期：2026-12-02
- 基线提交：`c10975f331ba7abd0ebc023896a522d8de19054c`（`main`，2026-12-01 18:40:18 +0800）
- 工作区状态：干净（`git status --short` 无输出）
- 审计方式：只读静态审计。未修改任何代码文件。
- 路径约定：以下路径均相对仓库根 `D:\Words\CarInfo`。

## 0. 审计边界与结论先行

本次审计覆盖 8 个维度：架构分层、状态管理、数据层与网络、UI 与设计一致性、性能、可访问性、测试与 CI、工程化配置。规模基线：

| 指标 | 数值 |
|---|---|
| Swift 总行数 | 23,515 |
| App 入口层 | 848 行（`AppStore.swift` 488 + `CarKeeperApp.swift` 360） |
| Features | 51 个文件 / 11,967 行 |
| Models | 22 个文件 / 3,318 行 |
| Stores | 6 个文件 / 510 行 |
| Design | 17 个文件 / 2,761 行（内层 16 个 2,568 行 + 顶层 `Design/Charts.swift` 193 行） |
| Services | 26 个文件 / 3,325 行（内层 11 个 1,723 行 + 顶层 15 个 1,602 行） |
| Tests | 1 个文件 / 786 行 / 74 个测试 / 14 个测试类 |
| 本地静态门禁 | 33 条 Python 门禁 + `check_style.js`，本次全绿（34/34） |

**一句话结论**：这不是“小学生做的”项目。设计系统、类型化契约、重试/刷新、钥匙串 PIN、34 条自制静态门禁都是真实资产；真正拖住它的是**状态与数据边界没有收口**——29 个单例、视图直连网络与 UserDefaults、`[String: Any]` 贯穿全栈、控车指令三条语义不同的执行路径，以及“本地不能编译、CI 不跑测试”的安全网缺口。视觉层有纪律，工程层靠自制门禁和 CI 编译兜底。

审计限制，先写在明处：

1. 本机没有 Swift/Xcode 工具链，无法编译、跑模拟器、做 Instruments 或 UI 测试。
2. 本机没有 `gh`，GitHub Actions API 触发限流，**无法核实当前 CI 通过率**。基线提交本身是 `fix(compile): 修正同心圆角签名与 NavState 主线程隔离（CI 首轮报错）`，说明上一提交 `88ea667` 的首轮 CI 未通过；当前提交是否已绿，需要看 Actions 页面。
3. 性能结论来自静态代码路径，不是实测帧率/启动耗时/能耗。
4. 可访问性结论来自静态修饰符与布局代码，不是 VoiceOver 实机走查。

## 1. 八维度记分卡

分数为 10 分制，含义是“距离同类高质量 iOS 应用的天花板还有多远”，不是代码量或工作量评分。

| # | 维度 | 分数 | 现状 | 天花板 | 差距 |
|---|---|---|---|---|---|
| 1 | 架构分层 | 4 | 已有 Models/Stores/Design/Features 目录，但源码分散在 3 个根（`CarKeeper/CarKeeper/`、`CarKeeper/Design/`、`CarKeeper/Services/`）；Features 直连 `AppStore.shared` 36 处、直连 `APIClient` 17 处；Models 反向依赖 SwiftUI 与 AppStore 静态键 | 单向依赖、按 Feature 切模块、组合根唯一、领域层零 UI/零持久化依赖 | 边界只是目录名；依赖方向存在环；没有模块化/访问控制 |
| 2 | 状态管理 | 3 | `AppStore` 单例 + 6 个子 Store + `NavState` 单例 + 29 个 `static let shared` + 30+ 个 UserDefaults/AppStorage 键（含集中常量与混淆键）+ 131 个 Feature `@State`；`@Observable` 与 `ObservableObject` 两套观察机制并存 | 单一事实源、单向数据流、可注入、可测试、无全局可变单例 | 同一事实有多份写入路径；局部视图各自拉取并回写全局缓存；无状态机 |
| 3 | 数据层与网络 | 4 | 有 `NetworkContracts` 类型化视图、`Retrier`、token 刷新、钥匙串存储、日志脱敏；但 `[String: Any]` 90+ 处（含注释共 94）、token 与 PIN 进 URL query、ATS 全开、`try?` 静默吞错、30 天消息全量拉取 | 传输层/契约层/仓储层分离；DTO 只在边界；统一错误模型；凭证不落 URL；离线缓存与增量同步 | 类型化契约是“旁路视图”，主链路仍是字典；安全与错误处理是补丁式 |
| 4 | UI 与设计一致性 | 7 | 令牌体系完整（346 行 Tokens），16 个 DS 组件，字号/颜色/间距/玻璃有 4 条专用门禁；深浅色动态色；Reduce Motion 有 6 处接入 | 单一设计系统、语义字体全量 Dynamic Type、iPhone/iPad 自适应、组件与页面同构 | 视图巨型化（6 个 490+ 行页面）；iPad 仅“拉伸”；176 处内联中文；无本地化；部分圆角/尺寸字面量仍在 |
| 5 | 性能 | 4 | 有停车退避（2s→60s）、历史节流、壁纸/天气并发保护；但行驶中 1.5s 轮询、非地图页每 300s 拉 30 天消息、维保照片 base64 塞 UserDefaults、每次冷启动强制 1.5s 闪屏 | 可观测的启动/帧率/能耗预算；增量同步；图片文件化；后台刷新系统化 | 没有性能基线、没有 signpost、没有能耗预算；热点路径靠人工约束 |
| 6 | 可访问性 | 5 | 101 处 accessibility 修饰符、27/51 个 Feature 文件有标签、语义字体为主、Reduce Motion 有处理、地图 Pin 有标签 | 全量 Dynamic Type、VoiceOver 全流程、对比度校验、焦点管理、自定义手势有等价操作 | 19 个 Feature 文件零 accessibility 修饰符；数字字体封顶 1.3x；36 处 `lineLimit(1)`、9 处固定高度；无 UI 测试/实机走查 |
| 7 | 测试与 CI | 3 | 74 个纯函数测试、14 个测试类；33 条静态门禁在 Linux 秒级跑；CI 只做 unsigned IPA 构建 | 单元/集成/UI/契约测试金字塔；CI 每次编译并跑测试；覆盖率门槛；失败可定位 | 测试不跑 CI；`CarKeeperTests` 被显式豁免；无 Store/网络/持久化/UI 测试；本地不能编译 |
| 8 | 工程化配置 | 5 | XcodeGen、零第三方依赖、无 entitlements、静态门禁覆盖广、`scan/_roots.py` 防“检查范围悄悄缩小” | 单一源码根、可复现构建、lint/format 进 CI、依赖策略、ADR、干净工作区 | 两个 Design/Services 根；SwiftLint 不在 CI 且规则自相矛盾；16,341 行历史文档；根 README 11 字节；无隐私清单 |

综合：**4.4 / 10**。设计系统是明显高于平均的部分；状态、测试、数据层是明显低于“可长期维护”门槛的部分。

## 2. 五个最伤人的问题

### 2.1 全局单例网：没有单一事实源，也没有可测试边界

**症状**：`AppStore` 名义上是协调器，实际仍是全局可变对象；视图绕过 Store 直接改全局状态、直接发请求、直接写 UserDefaults；导航状态是第二个单例；29 个 `static let shared` 把系统服务、历史存储、命令中心、天气、壁纸全部变成隐式依赖。

**证据**：

- `CarKeeper/CarKeeper/AppStore.swift:51`：`static let shared = AppStore()`；类声明为 `@unchecked Sendable`（`:50`）。
- `CarKeeper/CarKeeper/CarKeeperApp.swift:219`：`NavState` 也是 `static let shared`，且用 `ObservableObject`，与 `AppStore` 的 `@Observable` 是两套观察机制。
- 全仓 29 个 `static let shared`，包括 `APIClient`、`CommandCenter`、`HistoryStore`、`RefreshLoop`、`KeepAwake`、`WeatherService`、`WallpaperService`、`PhoneLocation`、`MemoryMonitor` 等。
- Features 中 36 处 `AppStore.shared`：例如 `CarKeeper/Features/Login/LoginView.swift:451-455` 直接写 `isLoggedIn`，`CarKeeper/Features/Map/MapSpineView.swift:6` 直接持有全局 Store，`CarKeeper/Features/Vehicle/VehicleView.swift:7` 同理。
- Features 中 17 处 `APIClient.shared`：例如 `ChargeView.swift:539`、`HealthDataView.swift:520`、`MessagesSection.swift:421`、`VehicleTelemetryView.swift:147`、`SiriShortcuts.swift:95`。这些页面各自拉取、各自 `saveCache`，绕过了 `RefreshLoop` 的节流与 `fetchGeneration` 的竞态保护。
- 30+ 个 UserDefaults/AppStorage 键（含集中常量与混淆键）；Features 里 6 处直接写：`VehicleView.swift:338`（维保照片）、`CommandCenter.swift:65`（待确认指令）、`MileageJournalSection.swift:63/70`、`MessageFeed.swift:131`、`EmergencyPanel.swift:288`。
- `AppStore.caches` 是计算属性（`AppStore.swift:69`），把 6 个子 Store 的原始缓存重新拼成 `[String: Any?]`；`cacheTimes` 又是另一份平行状态（`:80`）。同一事实存在“子 Store 的 cache”和“拼出来的 caches”两种读法。
- `saveCache` 的 `lastMissedSources` 只根据**本次 patch** 计算（`AppStore.swift:276-279`）。任何页面做一次局部成功刷新（例如 `MessagesSection` 只写 `messages`）都会把“其它源缺失”的全局状态清空，网络状态从 weak/offline 误变 online。

**影响**：同一个功能在不同入口行为不同；页面级请求与轮询互相覆盖；无法为 Store 写单元测试（构造不出隔离实例）；每次改动都要全仓 grep 调用点。这也是“越改越乱”的结构性原因。

**根因**：没有组合根（composition root），没有依赖注入，没有“视图只能读状态、只能发意图”的约束。88ea667 把状态拆成 6 个 Store 是正确方向，但只完成了“搬家”，没有完成“收口”。

### 2.2 `[String: Any]` 贯穿全栈，网络凭证进 URL，错误被静默吞掉

**症状**：网络返回的原始字典一路穿到 Store、ViewModel、View；类型化 `NetworkContracts` 只是旁路视图，不是边界。token 同时放在 Authorization header 和 URL query；控车 PIN 也进 query；ATS 允许任意明文加载；批量请求用 `try?` 吞错；响应信封在没有 `Success`/`Code` 时默认成功。

**证据**：

- `CarKeeper/Models/NetworkContracts.swift` 共 735 行，定义了 `CACar`、`CAChargeInfo`、`CAControlStatus` 等类型化视图；但文件头（`:8-35`）明确写着它“不替代 `[String: Any]` + `ci*` 管线”，原始字典仍是 `AppStore.caches` 的存储形态。需要说明的是：**问题不是“要换成严格 Decodable”**。真实后端存在大小写混用、同字段时而字符串时而数字、信封多套包装等漂移，严格解码会更脆。正确的方向是把容错下沉到**自定义解码策略**（`LosslessString`/`ci*` 语义的 `Decodable` 容器），让边界仍然类型化，同时保留现有容忍度；而不是把 `NetworkContracts` 删掉重写。
- Features/Models/Stores 中 `[String: Any]` 共 94 处（含注释；代码行 90 处，Features 24 处）；`AppStore.saveCache` 用 `switch` + `as? [String: Any]` 分发（`AppStore.swift:284-290`），类型不匹配时静默忽略。
- `CarKeeper/Services/API.swift:398`：`URLQueryItem(name: "token", value: TokenStore.currentToken())`；`:568` 的消息 URL 也直接拼 `token=`；`:689-690` 把 `pin`、`cmd`、`carId` 放进 query。即使 `request` 同时设置了 `Authorization: Bearer`（`:228-230`），token 仍然出现在 URL 里。
- `CarKeeper/project.yml:105` 与 `CarKeeper/Resources/Info.plist:52`：`NSAllowsArbitraryLoads: true`。所有实际端点都是 HTTPS，这个开关没有业务理由，只扩大攻击面。
- `AppStore.gather` 对每个源使用 `try? await`（`AppStore.swift:236-260`），网络错误、鉴权错误、解析错误全部折叠成 `nil`；`saveCache` 再把 `nil` 解释成“该源缺失”，无法区分“没网”“token 过期”“服务端 500”“解析失败”。
- `API.decodeEnvelope`（`API.swift:169-195`）在既没有 `Success` 也没有 `Code` 时把 `ok` 设为 `true`（`:180-187`）；服务端返回一个结构不完整的 JSON 时会被当成成功。
- 登录短信失败时把服务端原始响应拼进用户可见文案（`API.swift:347`），既泄露实现细节，也不利于文案统一。
- `TokenStore` 的钥匙串可访问性为 `kSecAttrAccessibleAfterFirstUnlock`（`API.swift:56`），而隐私页把“登录凭证”标成“生物识别保护”（`PrivacyDashboardView.swift:34`）——实际没有生物识别绑定；PIN 才是 `WhenUnlockedThisDeviceOnly`（`PinStore.swift:19`）。
- 没有 `PrivacyInfo.xcprivacy`；使用了 UserDefaults、文件时间戳等 required-reason API，若未来走 App Store 会卡审核。

**影响**：凭证可能通过 URL 日志、代理、崩溃报告、服务端访问日志泄露；PIN 是 6 位数字，泄露后果直接是控车权限；错误被吞导致“界面显示 0/已锁/已关”这类假正常状态；类型化契约的收益没有落到主链路。

**根因**：逆向接口的现实约束（服务端可能要求 query token）被当成了架构约束；没有 Transport / DTO / Repository 的分层，也没有错误分类。安全处理是“在日志层打码”，而不是“在源头不产生敏感 URL”。

### 2.3 控车指令有三条语义不同的执行路径

**症状**：同一条“锁车/开空调”指令，可能走轮询确认、可能 fire-and-forget、可能完全绕过历史记录。三条路径对“成功”的定义不同，导致执行记录、Toast、成功率、冷启动恢复都不一致。

**证据**：

- 路径 A（完整）：`CarKeeper/Features/Control/CommandCenter.swift:78` 的 `send` 发指令，拿到 `taskId` 后 `startPolling`（`:132`）每 5 秒查一次、最多 12 次，终态写 `commandHistory`（`:175-220`），并持久化 pending 任务（`:65`），冷启动 `resumePendingIfAny`（`:114`）。
- 路径 B（简化）：`CarKeeper/Stores/ControlStore.swift:43` 的 `sendControlCommand` 只发一次请求，HTTP 不抛错就写 `success: true, confirmed: false`（`:47-57`），不轮询、不持久化、不更新 `CommandCenter.running`。
- 路径 C（旁路）：`CarKeeper/Features/SiriShortcuts.swift:95` 直接调用 `APIClient.shared.sendControlCommand`，既不经过 `CommandCenter`，也不写 `commandHistory`。
- 路径 B 的真实调用点：`ControlView.swift:274`（`UpCarCondition`）、`MapQuickCommandMenu.swift:69`（地图快捷指令）、`EmergencyPanel`（文件头 `:17` 明确写着“完全绕开了 Control 页/地图快捷菜单”的流程）。
- 路径 A 的调用点：`ControlCommandFlow.swift:118` 的 `commands.send(...)`。
- 结果是同一个“执行记录”列表由两条路径写入，成功口径分别是“服务端受理”和“车端终态确认”；Siri 路径则完全不写。

**影响**：用户看到的“成功率”取决于从哪个入口操作；同一条指令在控制页显示“成功”，在地图快捷菜单可能只显示“已提交”；冷启动恢复只覆盖路径 A；Siri 操作在历史里查不到。这是典型的领域逻辑没有单一入口。

**根因**：`CommandCenter` 是 Feature 层的 `ObservableObject`，`ControlStore` 是 State 层的 Store，`APIClient` 是 Data 层；三层都能发指令，没有 `CommandService` 这一领域服务来统一状态机。

### 2.4 测试与 CI 安全网缺失：本地不能编译，CI 不跑测试

**症状**：74 个测试全是纯函数测试，没有一个 Store/网络/持久化/UI 测试；单元测试 job 已从 CI 删除，`CarKeeperTests` 被显式豁免；本机是 Windows，没有 Swift 工具链；唯一能验证编译的是昂贵的 macOS runner。

**证据**：

- `CarKeeper/Tests/PureLogicTests.swift` 786 行、14 个测试类、74 个 `func test`；覆盖 SkyLight、天气解析、充电站聚合、消息窗口、信封解析、纯助手、驾驶评分、消息流、车身状态、AppDomain、行程构建、地图助手、CarFeatures。对 `AppStore` 的测试只有 `normalizeCardOrder`（`:389-391`），没有 Store、API、Keychain、UserDefaults 迁移、并发竞态的测试。
- `.github/workflows/ios-build.yml:273-282`：单元测试 job 已删除；`CarKeeperTests` 不再被任何 CI 编译。
- `CarKeeper/project.yml:212-219`：`CarKeeperTests` scheme 保留但“CI 不再跑它”，并在 `scan/paths.py` 的“每个 target 都必须被 CI 编到”规则里显式豁免。
- CI 的 macOS job 只做 `xcodebuild build`（workflow `Build IPA` 步骤），没有 `test`；`build.sh` 也没有被 CI 调用。
- 本机静态门禁 `python scan/all.py` 输出末尾明确写着：“编译仍然只有 CI 能验：Swift 工具链不在这台机器上。”
- 基线提交 `c10975f` 的提交信息就是“CI 首轮报错”修复；`88ea667` 是 549 行 AppStore 改动 + 70+ 文件的大重构，首轮 CI 未过。大重构与“只能靠 CI 编译”叠加，反馈周期以“一轮 macOS runner”计。

**影响**：任何状态/数据层重构都无法在本地被证明正确；回归只能靠人肉点 app；测试数量看起来不少，但恰好绕开了最危险的部分（状态、网络、持久化、并发）。这就是为什么 88ea667 这种大拆分之后还要用 `fix(compile)` 收尾。

**根因**：把“macOS runner 10 倍计费”当成了不跑测试的理由，而不是把测试放进同一个 macOS job（build + test 共用一台 runner）；同时缺少可在 Linux 上跑的领域层测试（Swift 工具链不在 Windows，但领域层本可以设计成纯 Swift Package，用 Docker/Swift 容器跑）。

### 2.5 性能与持久化的几个“慢性出血点”

**症状**：行驶中 1.5 秒轮询、非地图页每 5 分钟拉 30 天消息、维保照片 base64 存 UserDefaults、每次冷启动强制 1.5 秒闪屏、历史序列全量 JSON 写 UserDefaults。单看每一处都有理由，合起来是没有能耗/启动/存储预算。

**证据**：

- `CarKeeper/Services/RefreshLoop.swift:19-25`：行驶中 `moving = 1.5` 秒；停车 `parkedFloor = 2` 秒，指数退避到 60 秒；非地图页 `page = 60` 秒；重负载 `heavy = 300` 秒。`:92-106` 行驶中每 10 个 tick 拉一次 `fetchCore`（4 个接口），其余 tick 拉 `fetchMotion`（location）。
- `CarKeeper/Services/API.swift:480-484`：`messageDays = 30`、`messageSliceDays = 7`、`messageCap = 300`；`:490-518` 用 `withTaskGroup` 并行拉 5 个 7 天窗口；`:538` 每个窗口最多 10 页、每页 `limit=2000`。`fetchVehicleData` 包含 messages（`AppStore.swift:219-225`），非地图页每 300 秒触发一次。
- `CarKeeper/Features/Vehicle/VehicleView.swift:61-62`：照片以 `jpegData(compressionQuality: 0.6)` 后 `base64EncodedString()`；`:338` 把整个字符串数组 JSON 编码写进 `UserDefaults`，没有数量/总大小上限。UserDefaults 会在启动时整体加载，照片越多启动越慢、内存越高。
- `CarKeeper/CarKeeperApp.swift:117-123`：冷启动固定 `Task.sleep(1_500_000_000)` 才隐藏 `SplashView`；`SplashView.swift:9` 自身动画 1.1 秒 + 0.4 秒溶解，合计 1.5 秒。这是每次冷启动的硬等待，不是“数据准备好就进”。
- `HistoryStore.swift:18-19`：SOC 2000 点、功率 1500 点；`:97-101` 每次保存把整个数组 JSON 编码写 UserDefaults。`CellHealthHistoryStore` 500 点、`TyreHistoryStore` 600 点同样写 UserDefaults。
- `CarKeeperApp.swift:171`：`MemoryMonitor` 每 10 秒采一次内存；`:175` 启动充电监控；`MapSpineView.swift:72` 的 `data` 计算属性每次访问都 `MapSpineData.build()`（虽然目前只在少数路径读取，但仍是隐式重计算）。
- 没有 `os_signpost`、没有启动/帧率/能耗基线，也没有在 CI 或本地跑 Instruments 的步骤。

**影响**：行驶中高频请求带来流量、电量、服务端压力；30 天消息全量拉取在弱网下很容易超时/失败，然后被 `try?` 吞掉；照片 base64 会让 UserDefaults 膨胀到数十 MB，启动和备份都受影响；1.5 秒闪屏是每天多次的固定成本。

**根因**：性能没有预算和观测，只有“局部节流”的补丁；持久化没有选型（UserDefaults 被当成数据库）；启动流程把品牌动画放在了数据加载之前，且没有“最短展示时间”和“数据就绪”并行。

## 3. 分维度详述

### 3.1 架构分层

**现状**

目录上已经有分层：`Models/`（领域模型、网络契约、ViewModel 纯函数、分析）、`Stores/`（6 个领域 Store）、`Design/`（令牌与组件）、`Features/`（51 个页面/组件）、`Services/`（API、日志、通知、天气等）。88ea667 把 `AppStore` 拆成 6 个子 Store，方向正确。

但源码根有三个：`project.yml:17-19` 同时声明 `CarKeeper/`、`Design`、`Services`。顶层 `CarKeeper/Services/` 有 15 个文件 1,602 行（`RefreshLoop`、`KeepAwake`、`WallpaperService`、`InsuranceManager` 等），内层 `CarKeeper/CarKeeper/Services/` 有 11 个文件 1,723 行（`API`、`MD5`、`RawLogStore`、`WeatherService` 等）；顶层 `CarKeeper/Design/Charts.swift` 193 行，内层 `CarKeeper/CarKeeper/Design/` 16 个文件 2,568 行。README 的目录树只画了内层（`CarKeeper/README.md:19-22`），新读者会以为顶层两个目录不存在。

依赖方向也有环：

- Models → UI：`CarKeeper/Models/AppDomain.swift:2` 导入 SwiftUI，`:16` 返回 `Color`。
- Models → AppStore/UserDefaults：`CarKeeper/Models/ViewModels+Vehicle.swift:28` 读 `UserDefaults`，`:32` 读 `AppStore.defaultServiceInterval`。
- Features → Data：17 处 `APIClient.shared`；Features → 全局状态 36 处；Features → UserDefaults 6 处。
- Services → AppStore：`Services/RefreshLoop.swift:50/85/114`、`Services/KeepAwake.swift:30/41`、`CarKeeper/Services/API.swift:118-119/487/819`。API 层反过来调 `AppStore.logout()`，形成 `API → AppStore → Stores → API` 的环。

**天花板**：一个 App 目标、一个源码根；`App/` 只做组装与路由；`Domain/` 纯 Swift（Foundation/CoreLocation，不含 SwiftUI/UserDefaults/AppStore）；`Data/` 负责传输、DTO、仓储、Keychain；`State/` 是可注入的 `@Observable` Store；`Features/<Feature>/` 只有 View + FeatureModel；`DesignSystem/` 无领域依赖。依赖只能指向内层，编译期/门禁可检查。

**差距**：当前是“按技术类型分目录”的单体，不是“按 Feature 切模块”的架构；没有访问控制（全 internal）；没有组合根；Models 不是纯的；Services 不是无状态的。88ea667 只完成了 Store 搬家，没有完成依赖收口。

**值得保留**：`NetworkContracts` 的类型化视图、`Analysis` 的纯函数、`Design` 的令牌、`scan/_roots.py` 对“检查范围”的硬约束。

### 3.2 状态管理

**现状**

- `AppStore` 是 `@MainActor @Observable final class`，持有 6 个子 Store（`AppStore.swift:54-59`）、会话状态（`isLoggedIn`/`phone`/`user`）、`caches` 聚合、`cacheTimes`、`lastMissedSources`、`fetchGeneration`、`cardOrder`。
- `NavState` 是 `ObservableObject` 单例（`CarKeeperApp.swift:218-219`），管 `currentToast`、`homeSub`、`pendingDeeplink`、`pendingQuickAction`。
- 29 个 `static let shared` 覆盖网络、命令、历史、天气、壁纸、定位、监控、提醒等。
- 30+ 个 UserDefaults/AppStorage 键（含集中常量与混淆键）；131 个 Feature `@State`；1 个 `@StateObject`（`NavState`）；12 个 `@ObservedObject`。
- 4 个自定义 Notification 名称，12 处 post/publisher：`.pinConfirmed`、`.tempConfirmed`、`.didLogout`、`.locationUpdated`。
- 5 个 `@unchecked Sendable`：`AppStore`、`NavState`、`APIClient`、`RawLogStore`、`WallpaperService`。

**问题**

1. 同一事实多份写入：`charge.cache` 既被 `AppStore.saveCache` 写，也被 `ChargeView.load` 写；`control.cache` 被 `saveCache`、`ControlView`、`VehicleTelemetryView`、`CommandCenter.finish` 写；`messages` 被 `saveCache` 和 `MessagesSection.load` 写。
2. `caches` 是计算属性，读的时候重新拼字典；`cacheTimes` 是平行状态，可能出现“有数据没时间/有时间没数据”。
3. `saveCache` 的缺失源判断只看本次 patch（`:276-279`），局部刷新会清空全局缺失状态。
4. `fetchGeneration` 只保护 `fetchCore/fetchVehicleData/fetchMotion`，不保护页面级 `saveCache`；页面请求与轮询请求可能乱序覆盖。
5. `NavState` 与 `AppStore` 两套观察机制，SwiftUI 里 `@StateObject` 和 `@Observable` 混用；`NavState` 还承担 Toast、导航、Siri 反馈、快捷指令预置四种职责。
6. 业务状态机缺失：控车有 `busy/running/lastResult` 三个布尔/可选拼出来的状态；没有 `enum CommandState`，非法组合（busy=true 且 running=nil 等）只能靠约定。

**天花板**：一个 `AppState`（会话/全局 UI） + 每个领域一个 `@Observable` Store，全部通过 `Environment` 注入；视图只读状态、只发 `Intent`；所有写入经过 Store 方法；持久化在 Store 之下；导航是一个可测试的 `Navigator`；控车是一个显式状态机。

**差距**：当前是“全局对象 + 局部 @State + 通知”的混合模型，不是单向数据流；没有可注入性，也没有状态机。

### 3.3 数据层与网络

**现状**

- `APIClient` 844 行，单例，`@unchecked Sendable`；`URLSessionConfiguration.default`，15s/60s 超时，无证书固定。
- 认证：`TokenStore` 用 Keychain 存 token（`AfterFirstUnlock`），支持 refresh、`AtomicTaskHolder` 防并发刷新、`invalidationLock` 防重复登出；这部分设计是好的。
- 请求：`request` 支持重试（`Retrier.global`，4 次、指数退避、抖动），`sendControlCommand` 明确 `retryable: false`，登录/短信也 false；这部分也是好的。
- 响应：`decodeEnvelope` 容错大小写、字符串化 JSON、`code == 0/200`；`classifyResponse` 识别 401/403/`token expired`。
- 契约：`NetworkContracts` 735 行类型化视图，覆盖 user/cars/charge/control/location/pm25/check/messages。
- 日志：`RawLogStore` 60 条环形缓冲，按 key 正则脱敏 token/pin/phone/vin/地址等；DevView 可复制全部日志（`DevView.swift:151/160`）。

**问题**

1. 类型化契约没有成为边界：主链路仍是 `[String: Any]`，`NetworkContracts` 是“读的时候套一层”。
2. 凭证进 URL：token（`:398`、`:568`）、PIN（`:689`）。即使日志层脱敏，URL 仍可能进入系统网络日志、代理、服务端访问日志。
3. ATS 全开（`project.yml:105`），没有证书固定；对一个持有控车权限的 App 来说，这是不必要的风险。
4. 错误模型太薄：`APIError` 只有 message/expired/noRefresh/statusCode；没有“网络/超时/解析/业务/鉴权/限流”分类；`gather` 用 `try?` 把错误全部变成 nil。
5. 信封默认成功：没有 `Success`/`Code` 时 `ok = true`，可能把错误响应当成功。
6. 消息拉取策略：30 天、5 窗口并行、每窗口 10 页 × 2000 条，最后只保留 300 条；没有增量游标、没有 ETag/If-Modified-Since、没有本地消息库。
7. 隐私声明与实现不一致：隐私页写“登录凭证 生物识别保护”（`PrivacyDashboardView.swift:34`），实际 token 是 `AfterFirstUnlock`（`API.swift:56`）；没有 `PrivacyInfo.xcprivacy`。
8. 服务端原始响应进用户文案（`API.swift:347`）。

**天花板**：`Transport`（URLSession、重试、超时、证书）→ `AuthService`（token 生命周期、刷新、登出）→ `Endpoint`（请求构造，凭证不进 URL）→ `DTO`（Decodable/Encodable，容错在解码器）→ `Repository`（缓存、增量、错误映射）→ `Domain`。错误是枚举；UI 只看到领域错误；日志只记录脱敏后的结构化事件。

**差距**：当前把“能打通”放在了“可维护/可审计”之前；安全是日志层补丁，不是传输层约束。

### 3.4 UI 与设计一致性

**现状（这是最强的一项）**

- `Tokens.swift` 346 行：动态色、语义字体、间距、圆角、阴影、动效、触觉、图标尺寸、字距。
- 16 个 Design 组件：`DSContainers`、`DSRows`、`DSGlass`、`DSInstruments`、`DSFeedback`、`DSSegmentPicker`、`DSSwipeStrip`、`GlassCard`、`ArcStack`、`CardFit`、`StackSpec`、`SkyLight` 等。
- 门禁：`scan/design.py` 限制字号/颜色字面量只出现在令牌文件；`scan/spacing.py` 限制间距；`scan/glass.py` 限制玻璃入口；`check_style.js` 限制 120 列。本次 34 条全绿。
- 深浅色：`tokenDynamic`/`UIColor` 动态色；`TokensShadow` 对深色模式单独调了阴影为冷色光晕。
- Reduce Motion：`DSSwipeStrip`、`TripsEventsView`、`MapSpineView` 等 6 处接入。

**问题**

1. 页面巨型化：`ChargeView` 555 行、`HealthDataView` 535、`TripsEventsView` 522、`MapSpineView` 504、`LoginView` 499、`VehicleView` 493。页面同时承担布局、数据拉取、业务判断、文案拼接。
2. 双端一致性：`TARGETED_DEVICE_FAMILY: 1,2`（`project.yml:129`），`UIApplicationSupportsMultipleScenes: true`，`MapSpineView.swift:396` 在 regular size class 下 `openWindow(id: detail)`；但只有 1 处 `horizontalSizeClass` 使用，`CarKeeperApp.swift:83-86` 的注释还写着“本项目只有手机单窗口，没有 iPad 分屏/Stage Manager 要考虑”。实际是“声明了 iPad 多窗口，但布局基本是手机拉伸”。
3. 文案：176 处 `Text("...")` 内联中文；0 处 `LocalizedStringKey`/`NSLocalizedString`；`CFBundleLocalizations` 只有 `zh_CN`。如果产品确定只做中文，这不是 bug；但“文案统一/可审校”没有基础设施。
4. 排版细节：19 处 `cornerRadius: [0-9]` 字面量在 Features；36 处 `lineLimit(1)`；9 处固定高度；这些在大字号/长文案下会裁切。
5. 图标/图表：`Design/Charts.swift` 在顶层根，和内层 Design 分开；图表没有统一的空态/加载态/大字号策略。

**天花板**：一个 DesignSystem 根；所有页面用同一套容器/行/图表/空态；语义字体全量 Dynamic Type；iPhone/iPad 两套布局（或明确 iPhone-only）；文案集中管理；组件有预览与快照测试。

**差距**：令牌层已经很好，页面层还没有“组合而非堆叠”的纪律；iPad 是声明了但没设计；文案没有单一来源。

### 3.5 性能

**现状**

- 轮询：`RefreshLoop` 行驶 1.5s、停车 2s→60s 退避、非地图页 60s、重负载 300s；有 `modeChanged`/`pageArrived` 触发；这部分比“固定 1s 轮询”成熟。
- 并发：`WeatherService` 合并 in-flight 请求并 60s 失败重试；`WallpaperService` 有并发保护；`HistoryStore` 后台队列 + 20s 节流；`getMessages` 并行窗口。
- 缓存：6 个 Store 持有原始缓存；`fetchGeneration` 防切车竞态。
- 启动：`SplashView` 1.1s 动画 + 0.4s 溶解，`CarKeeperApp` 固定 1.5s 后进主界面；主界面 `.task` 再 `bootstrap`，root `.onAppear` 也 `bootstrap`（有 `bootstrapTask` 去重）。
- 监控：`MemoryMonitor` 10s、`ChargingStatusMonitor`、`RefreshLoop`、`KeepAwake` 都在启动时拉起。

**问题**

1. 没有性能基线：没有启动耗时、帧率、内存峰值、能耗、网络请求数的记录；无法判断 1.5s 轮询是否真的必要。
2. 消息全量拉取：30 天 × 5 窗口 × 10 页 × 2000 条，最后只留 300 条；非地图页每 5 分钟一次。弱网下这是最重的请求。
3. 持久化选型：维保照片 base64 进 UserDefaults；历史序列全量 JSON 进 UserDefaults；没有文件/SQLite/分页。
4. 启动固定等待：1.5s 闪屏与数据加载串行；`SplashView` 的动画时长和 `CarKeeperApp` 的 sleep 是两处硬编码，容易漂移。
5. 视图重计算：`MapSpineData.build()` 在 `MapSpineView.swift:72` 是计算属性；`caches` 每次读都新建字典；大量 `VM.*` 在 body 里重复调用。
6. 后台行为：`RefreshLoop`/`KeepAwake` 在登录后常驻，登出才停；没有 scenePhase 暂停/恢复策略（除生物识别锁）。

**天花板**：启动 < 1.5s（冷启动到可交互）、滚动 60fps、静止能耗 < 1%/h、消息增量同步、图片文件化 + 缩略图、请求数/流量有预算、Instruments/signpost 可回归。

**差距**：当前有“局部优化”，没有“预算与观测”；最重的请求和最慢的持久化都在主路径上。

### 3.6 可访问性

**现状**

- 101 处 `accessibilityLabel/Hint/Value/AddTraits`；27/51 个 Feature 文件至少有一处；`MapCarPin`、`MapSpotPin`、`DSSwipeStrip` 的标签都有显式标签/选中态/`accessibilityAction`。
- 语义字体为主：`TokensTypo.title/body/caption` 用 `Font.title` 等；数字用 `scaledSize` 做 `UIFontMetrics` 缩放。
- Reduce Motion 6 处；`DSSwipeStrip` 用 `fadeAnim/settleAnim` 降级。
- 深色模式有动态色；玻璃层有 `tier` 与对比度考虑。

**问题**

1. 19 个 Feature 文件零 accessibility 修饰符（按 `accessibilityLabel/Hint/Value/Action/Element/Hidden/AddTraits/SortPriority/ReduceMotion` 实际使用统计；仅注释提到不算）：`DestinationCalculatorView`、`CommandCenter`、`ControlBody`、`ControlCommandFlow`、`ControlHeaderSection`、`DevView`、`MessageProbeSection`、`HomeMode`、`MapCameraFollow`、`MapNowCard`、`MapSpineAnnotations`、`MapSpineData`、`PrivacyDashboardView`、`QuickActions`、`SiriShortcuts`、`SplashView`、`MessageFeed`、`MileageJournalSection`、`VehicleTelemetryView`。
2. 数字字体封顶：`Tokens.swift` 的 `scaledSize` 把缩放限制在 1.3x（`:236-240`），`data/dataSmall` 限制 1.2x。理由写在注释里（避免撑爆固定容器），但这意味着最大字号用户看不到完整放大。
3. 固定布局：36 处 `lineLimit(1)`、9 处固定高度、只有 2 处 `minHeight: TokensSize.tap`；大字号/长文案会裁切或点不到。
4. 自定义手势：`DSSwipeStrip` 有 `accessibilityAction`，但没有 `accessibilityAdjustableAction`；VoiceOver 用户无法像滑动那样连续调档。地图的自定义 Pin 有标签，但地图整体没有“元素列表/焦点顺序”策略。
5. 对比度：玻璃叠在地图/壁纸上，`TokensPalette.secondary/tertiary` 的对比度没有自动校验；没有 contrast 测试。
6. 焦点：只有 `LoginView` 用 `@FocusState`；表单/弹窗没有焦点管理；`MapShellView` 的 `accessibilitySortPriority(0)` 是全局 0，等于没有排序。

**天花板**：全量 Dynamic Type（含数字，用布局自适应而不是封顶）、VoiceOver 全流程可完成、对比度 4.5:1、焦点顺序合理、所有自定义手势有等价按钮/可调节操作、UI 测试覆盖关键路径。

**差距**：有“点状补标签”，没有“全流程走查”；封顶缩放是理性妥协，但不是无障碍达标。

### 3.7 测试与 CI

**现状**

- 74 个测试、14 个类、786 行，全部是纯函数/纯值类型测试；覆盖了最容易出错又最难手测的逻辑（太阳高度、天气解析、充电站聚合、消息窗口、信封解析、行程构建、CarFeatures）。
- 33 条 Python 门禁覆盖：路径存在、设计令牌、报文键大小写、跨文件 private、未声明符号、嵌套 SDK 同名、场景接线、不可达代码、孤儿 View、入口唯一、真机崩溃构造、作用域、付费能力、文案、lint 配置、三元运算符、枚举成员、间距、固定高度、print、玻璃、extension、init、图标、性能、本地存储键。这是本项目最被低估的资产。
- CI：`static-gate`（Ubuntu，33 条 + check_style，10 分钟超时）→ `build-unsigned-ipa`（macOS，20 分钟超时，xcodebuild Release，打包 IPA，上传 Release）。
- 没有测试 job；没有覆盖率；没有 UI 测试；没有网络契约测试（fixture 只存在于 `API-FIELD-MAP.md` 文档里）；没有快照测试。

**问题**

1. 测试与风险错位：最危险的 Store/网络/持久化/并发没有测试；纯函数测试很扎实，但重构 AppStore 时保护不到。
2. 测试不跑 CI：`CarKeeperTests` 被豁免，测试代码本身可能编译不过（a96d1e0 就修过“新测试编译错误”）。
3. 本地不能编译：Windows 无 Swift 工具链；`build.sh` 是 macOS 脚本；所有编译反馈都要等 CI。
4. 门禁是自制的：33 条 Python 脚本 + 53KB 的 `scan.py`，维护成本高；它们能查“符号存在/作用域/命名”，查不了类型、协议一致性、并发安全。
5. 没有失败注入：网络超时、401、刷新失败、JSON 漂移、切车竞态都没有可重复的测试。

**天花板**：领域/数据层单元测试 + 契约测试（用脱敏抓包做 fixture）+ Store 集成测试 + 关键路径 UI 测试；CI 每次 push 在同一个 macOS job 里 build + test；覆盖率门槛（Domain/Data ≥ 70%，整体 ≥ 50%）；静态门禁保留但瘦身。

**差距**：测试数量不是问题，**测试位置**是问题；CI 不是没有，**CI 不验证行为**是问题。

### 3.8 工程化配置

**现状**

- XcodeGen 2.43.0，`project.yml` 是唯一工程源；无 SPM/CocoaPods 依赖；无 entitlements（免费账号清理后的结果）；`TARGETED_DEVICE_FAMILY: 1,2`，iOS 26.0，Portrait only。
- 33 条 Python 门禁 + `check_style.js`；`scan/all.py` 从 CI 工作流解析清单，避免本地/CI 漂移；`scan/_roots.py` 防“根目录不存在导致检查范围悄悄缩小”。
- `.swiftlint.yml` 存在，但 CI 不跑 SwiftLint；`line_length` 被禁用（`:7`），而 `check_style.js:24` 又强制 120 列；`warning_threshold: 100`、`error_threshold: 50` 的语义也反了（错误阈值低于警告阈值）。
- `build.sh` 是本地脚本（SwiftLint + xcodebuild + 图标校验），CI 不用它；`--fast`/`--clean`/`--no-lint` 参数与 CI 行为不一致。
- 文档：`CarKeeper/*.md` 共 16,341 行，其中 `REFACTOR_SUMMARY.md` 4,867 行、`REDESIGN-STATUS.md` 4,851 行、`HANDOFF.md` 3,873 行；根 `README.md` 只有 11 字节（`# CarInfo`）。
- 工作区：根目录有 `changan_net_log_20260922.log`（83KB，含真实 PII，已 gitignore）、`clogs.txt`/`clogs.zip`/`clog_*.txt`、`conversation.md`；空目录 `.freebuff`、`.impeccable`、`_captmp`、`state`；`scan/baseline/` 86 个文件未跟踪（gitignore），`scan/baseline_cache.json`/`sdk_cache.json` 跟踪。
- 没有 `PrivacyInfo.xcprivacy`；`NSAllowsArbitraryLoads: true`；没有 CHANGELOG/版本策略/ADR 目录。

**天花板**：一个源码根、一个 lint/format 配置、CI 跑 lint + build + test；依赖策略（零依赖也可以，但要写清楚）；文档分层（README/架构/ADR/运维），历史轮次归档；工作区干净；隐私清单齐全；构建可复现（固定 Xcode/XcodeGen 版本，已有 XcodeGen 固定）。

**差距**：配置不是“少”，而是“多套且互相矛盾”；文档不是“少”，而是“没有索引、没有归档”；工作区不是“脏”，而是“本地杂物与仓库边界不清”。

## 4. 值得保留的资产

重构不是推倒重来。以下资产应原样保留或只做轻量整理：

1. **设计令牌与组件**：`Tokens.swift` 的语义色/字体/间距/圆角/动效体系，16 个 DS 组件，深浅色与 Reduce Motion 处理。
2. **静态门禁**：33 条 Python 门禁 + `check_style.js` + `scan/all.py` 的“清单唯一来源”设计；尤其是 `_roots.py`、`paths.py`、`design.py`、`keys.py`、`oneentry.py`、`traps.py`、`localstore.py`。
3. **类型化契约**：`NetworkContracts.swift` 的字段文档与容错解析，是后续 DTO 层的现成素材。
4. **网络韧性**：`Retrier` 的指数退避/抖动、`AtomicTaskHolder` 的并发刷新合并、`invalidationLock` 的重复登出保护、`fetchGeneration` 的切车竞态保护。
5. **安全存储**：`PinStore` 的 `WhenUnlockedThisDeviceOnly`、`TokenStore` 的 Keychain 迁移与日志脱敏规则。
6. **纯函数测试**：74 个测试是领域层的种子，迁移时应保留并扩展，不是删除重写。
7. **产品知识**：`API-FIELD-MAP.md`、`DESIGN-SPEC.md`、`HANDOFF.md` 里的真实抓包字段、设计决策、踩坑记录；应归档/索引，而不是继续追加。

## 5. 未知与风险

| 未知 | 影响 | 建议 |
|---|---|---|
| 当前 CI 是否已绿 | 基线是否可安全开工 | 开工前在 Actions 页面确认 `c10975f` 的 static-gate + build 均绿；不绿先修 |
| 服务端是否接受 token 只走 header | 能否移除 URL token | 用一台测试设备抓包验证；不接受则保留 query，但必须确保不落日志/不缓存 |
| 服务端是否接受 PIN 走 body/header | 能否移除 URL PIN | 同上；不接受则至少改成 POST body + 禁止 URL 日志 |
| iPad 是否真实需求 | 是否投入自适应布局 | 产品拍板；若否则改 iPhone-only，删多窗口声明，减少一致性负担 |
| iOS 26 最低版本是否必须 | 可安装用户范围 | 产品拍板；若可降到 iOS 18，可使用更成熟的 API/更多设备 |
| 维保照片/历史数据的用户量 | 迁移成本与风险 | 先做只读统计；迁移必须可回滚、保留原数据一个版本 |
| 控车“成功”的产品定义 | 统一指令路径后 UX 变化 | 产品拍板：服务端受理即成功，还是车端终态才成功；建议统一为“已提交/已确认”两态 |

## 6. 结论

这个项目的视觉与设计系统已经过了“能看”的阶段，静态门禁也说明作者有很强的工程自律；真正的问题是**架构没有跟着功能一起长大**：状态是全局的、数据是字典的、命令是多路径的、测试是旁路的。继续在现有结构上做“页面级修补”，只会让 29 个单例变成 40 个、让 `[String: Any]` 变成 150 处。

建议按《REFACTOR_PLAN_2026-12-02.md》的 7 个批次（批次 0-6）推进：先收口源码根与 CI 安全网，再依次替换数据边界、状态边界、Feature 边界，最后做设计/无障碍/性能收尾。每一批都必须可编译、可回滚、行为不变；控车语义、iPad、iOS 版本、CI 预算这四件事需要先拍板。
