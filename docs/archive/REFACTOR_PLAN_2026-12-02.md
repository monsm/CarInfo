> 已归档：本文已被 `docs/REFACTOR_AUDIT_2026-12-04.md`（第二轮审计）取代；保留作时间线记录。

# CarInfo / 长安车管家 重构总纲

- 制定日期：2026-12-02
- 基线提交：`c10975f331ba7abd0ebc023896a522d8de19054c`（`main`）
- 配套审计：`docs/REFACTOR_AUDIT_2026-12-02.md`
- 状态：方案，未写任何业务代码。开工前需要用户对第 6 节的 6 件事拍板。

## 1. 目标与原则

### 1.1 一句话目标

把当前“设计系统已成形、状态与数据边界未收口”的单体应用，重构为**单一事实源、类型化边界、可测试、可渐进迁移**的 SwiftUI 应用；视觉与交互不倒退，功能不丢失，每一批都可编译、可回滚。

### 1.2 六条原则

1. **先收口，再拆分**：先把三个源码根、两套观察机制、多条命令路径收成一个，再谈模块化。
2. **边界用类型表达**：Domain/State/Features 不再出现 `[String: Any]`；字典只允许存在于 Data 解码与调试 raw dump。
3. **依赖只指向内层**：Features → State → Domain；State → Data 的协议；Data → Domain；Domain 只依赖 Foundation/CoreLocation；DesignSystem 不依赖领域。
4. **行为不变**：结构批次不改用户可见行为；行为变更单独提交、单独验收、必要时加开关。
5. **测试跟着风险走**：先给 Store/命令/网络/持久化补测试，再动它们；纯函数测试保留。
6. **不写代码注释**：遵守本项目“代码无注释”的约定；设计决策写 `docs/` 下的 ADR/架构文档，不写进 Swift 文件。

## 2. 目标架构

### 2.1 目录

```
CarKeeper/
├─ project.yml
├─ CarKeeper/
│  ├─ App/
│  │  ├─ CarKeeperApp.swift          # @main，只做 Scene/生命周期
│  │  ├─ AppEnvironment.swift        # 组合根：构造所有 Store/Repository/Service
│  │  ├─ Router.swift                # 深链/快捷指令/Siri/通知 → Route
│  │  └─ AppDelegate.swift           # UIKit 桥接（快捷操作、通知回调）
│  ├─ Domain/
│  │  ├─ Models/                     # Car/Charge/Control/Trip/Health/User/Command
│  │  ├─ Analysis/                   # 纯函数分析（现 Analysis*.swift）
│  │  ├─ Services/                   # 协议：CommandService/VehicleRepository/...
│  │  └─ Errors/                     # AppError 枚举
│  ├─ Data/
│  │  ├─ API/
│  │  │  ├─ Transport.swift          # URLSession/重试/超时/证书
│  │  │  ├─ AuthService.swift        # token 生命周期/刷新/登出
│  │  │  ├─ Endpoints.swift          # 请求构造，凭证不进 URL
│  │  │  ├─ DTO/                     # Decodable/Encodable，来自 NetworkContracts
│  │  │  └─ Mappers/                 # DTO ↔ Domain
│  │  ├─ Repositories/               # Vehicle/Charge/Control/Trip/Health/User
│  │  ├─ Persistence/
│  │  │  ├─ KeychainStore.swift
│  │  │  ├─ PreferencesStore.swift   # UserDefaults 唯一入口
│  │  │  ├─ FileStore.swift          # 照片/大对象
│  │  │  └─ HistoryStore.swift       # 文件或 SQLite，带迁移
│  │  └─ Logging/                    # 结构化、脱敏、可导出
│  ├─ State/
│  │  ├─ AppState.swift              # 会话 + 全局 UI（Toast/网络状态）
│  │  ├─ SessionStore.swift
│  │  ├─ VehicleStore.swift
│  │  ├─ ChargeStore.swift
│  │  ├─ ControlStore.swift
│  │  ├─ LocationStore.swift
│  │  ├─ TripStore.swift
│  │  ├─ HealthStore.swift
│  │  └─ CommandService.swift        # 唯一指令状态机
│  ├─ DesignSystem/
│  │  ├─ Tokens/
│  │  ├─ Components/
│  │  └─ Charts/
│  ├─ Features/
│  │  ├─ Map/ Charge/ Control/ Vehicle/ Trips/ Mine/ Login/ Onboarding/ ...
│  │  └─ 每个 Feature = View + FeatureModel + 局部组件
│  └─ Resources/
└─ Tests/
   ├─ DomainTests/
   ├─ DataTests/
   ├─ StateTests/
   ├─ FeatureTests/
   └─ Fixtures/                      # 脱敏抓包 JSON
```

### 2.2 依赖规则

| 层 | 可以依赖 | 禁止 |
|---|---|---|
| App | 所有层 | 业务逻辑 |
| Features | State、Domain、DesignSystem | Data 具体实现、UserDefaults、APIClient、全局单例 |
| State | Domain、Data 的协议 | SwiftUI、具体网络、UserDefaults |
| Data | Domain | SwiftUI、State、Features |
| Domain | Foundation/CoreLocation | SwiftUI、UserDefaults、AppStore、网络 |
| DesignSystem | SwiftUI/UIKit | Domain/State/Data |

新增三条门禁，和现有 34 条一起跑：

1. `scan/nosingleton.py`：Features/State 下禁止新增 `static let shared`（白名单只允许 App/组合根）。
2. `scan/nodirectdata.py`：Features 下禁止 `APIClient`、`UserDefaults`、`AppStore.shared`。
3. `scan/notypedict.py`：Domain/State/Features 下禁止 `[String: Any]`（Data 解码与 `RawPayload` 调试类型除外）。

### 2.3 关键机制

**组合根**：`AppEnvironment` 在 `CarKeeperApp.init` 构造一次，持有 `AppState`、各 Store、各 Repository、`CommandService`、`Router`；通过 `.environment(...)` 注入。删除所有 `static let shared`（系统级无状态工具如 `MD5` 保留为 enum/static func）。

**单向数据流**：View 读 `@Environment(AppState.self)`/`@Environment(VehicleStore.self)`；View 调 Store 的 `Intent` 方法；Store 调 Repository；Repository 返回 `Result<DomainModel, AppError>`；Store 更新 `@Observable` 属性；View 自动刷新。禁止 View 直接写 Store 的存储属性。

**唯一指令状态机**：

```
enum CommandState: Equatable {
    case idle
    case sending(CommandIntent)
    case accepted(taskId: String)
    case polling(taskId: String, attempt: Int)
    case confirmed(CommandResult)
    case failed(CommandResult)
    case timedOut(CommandResult)
}
```

所有入口（控制页、地图快捷菜单、应急面板、Siri、主屏快捷操作）只调用 `CommandService.submit(intent:)`；由它统一 PIN/生物识别门禁、发送、轮询、历史写入、Toast、冷启动恢复。`ControlStore.sendControlCommand` 删除；`SiriShortcuts` 不再直连 `APIClient`。

**类型化边界**：`NetworkContracts` 的类型化视图升级为 `Data/DTO` 的 `Decodable` 结构；`APIClient` 返回 `DTO`，Repository 映射为 Domain；`RawPayload` 只给 `RawDataSection`/`DevView` 的原始转储用，且不进入 Store。

**持久化分层**：

- Keychain：token、PIN（PIN 保持 `WhenUnlockedThisDeviceOnly`）。
- `PreferencesStore`：小配置、开关、选中车辆、UI 偏好；所有 key 集中声明，禁止散落。
- `FileStore`：维保照片、壁纸、导出文件；照片存原图 + 缩略图，不在 UserDefaults。
- `HistoryStore`：SOC/功率/电芯/胎压历史，文件或 SQLite；带版本号与迁移；退出登录清理策略不变。

**安全**：

- token 只走 `Authorization` header；若服务端必须 query token，则把 query token 限制在必要端点，并确保 Transport 层不记录完整 URL、不缓存带 token 的响应。
- PIN 不进 URL；优先 body，服务端不接受时用 header/加密字段，并记录为已知例外。
- ATS：移除 `NSAllowsArbitraryLoads`；如个别域名必须例外，改成 `NSExceptionDomains` 并写理由。
- 增加 `PrivacyInfo.xcprivacy`，声明 UserDefaults/文件时间戳等 required-reason API。
- 日志：结构化事件（method/path/status/duration/errorCode），不记录 body；raw 日志只在 Debug 构建可用。

**性能**：

- `PollingPolicy` 独立类型：输入 scenePhase、是否地图、是否行驶、网络质量、上次刷新时间，输出下一次间隔；默认行驶 2s、停车 2s→60s、后台暂停；可配置、可测试。
- 消息同步改增量：首次 7 天，之后用 `startTime=lastSync`；本地保存消息/行程；重负载不再每 5 分钟拉 30 天。
- 启动：Splash 最短展示 0.6s，与 bootstrap 并行；数据就绪即可进；移除 1.5s 硬 sleep。
- 图片：文件化 + 缩略图 + 总量上限；`UIImage` 不长期持有全尺寸。
- 加 `os_signpost`：启动、首屏、消息同步、命令轮询；Instruments 模板写进 `docs/PERF.md`。

## 3. 分批迁移路径

总工期按“1 人、熟悉代码、每天 4-6 小时”估算约 **4-6 周**（20-32 人日）。每批结束都必须：CI 绿、静态门禁绿、行为不变（除标注的行为批次）、可回滚。

### 批次 0：基线冻结与安全网（1-2 人日）

**目标**：在动结构之前，先确认基线可编译、测试可跑、失败可定位。

**动作**：

1. 在 GitHub Actions 确认 `c10975f` 的 `static-gate` 与 `build-unsigned-ipa` 均绿；不绿先修，不开工。
2. 打标签 `refactor-baseline-2026-12-02`。
3. 把单元测试接回 CI：优先在同一个 macOS job 里 `xcodebuild test`；如果 `macos-latest` 的默认模拟器运行时与 iOS 26.0 deployment target 不匹配，退化为 `build-for-testing` + `test-without-building` 指定可用模拟器，或把 Domain 纯函数测试抽成 Swift Package 在 Linux 容器里跑。**这一步必须先验证可行性再写进 CI，不能假设 `xcodebuild test` 一定能跑。**
4. 给 `AppStore`/`Store`/`CommandCenter`/`APIClient` 补“特征测试”（characterization tests）：不改变行为，只锁定当前输入输出；优先补登出、切车、401 刷新、局部 `saveCache`、命令成功/失败/超时。
5. 在 `docs/` 建 `ARCHITECTURE.md`、`ADR/0001-layering.md`、`PERF.md` 模板；历史轮次文档后续归档。

**验收**：

- CI 的 macOS job 里 74 个测试全绿，日志可下载。
- 基线标签存在；`scan/all.py` 34/34 绿。
- 新增特征测试至少覆盖：登出清理、切车竞态、401→refresh→重试、命令超时、局部缓存刷新。

**回滚**：只加测试/CI，不改业务代码；回滚即 revert。

### 批次 1：源码根收口（2-3 人日）

**目标**：一个 App 目标、一个源码根；消除 `CarKeeper/Design` 与 `CarKeeper/Services` 两个顶层根。

**动作**：

1. `git mv CarKeeper/Services/*.swift CarKeeper/CarKeeper/Services/`（或按目标架构落到 `Data/`/`Services/`，本批先只搬家，不改类型）。
2. `git mv CarKeeper/Design/Charts.swift CarKeeper/CarKeeper/Design/Charts.swift`。
3. `project.yml` 只保留 `- path: CarKeeper/`；删除 `- path: Design`、`- path: Services` 及大段历史注释（配置里的解释移到 `docs/`）。
4. 更新 `scan/_roots.py`、`check_style.js` 的目录清单、`CarKeeper/README.md` 的目录树、`docs/ARCHITECTURE.md`。
5. 跑 `xcodegen generate` + `scan/all.py` + CI。

**验收**：

- `project.yml` 只有一个源码根；`xcodegen generate` 成功；CI 编译绿；34 条门禁绿。
- 全仓无重复类型名；`scan/_roots.py` 的根目录与实际一致。
- README 目录树与真实结构一致。

**回滚**：纯文件移动，revert 一个 commit 即可。

### 批次 2：数据边界与网络安全（3-5 人日）

**目标**：DTO 成为网络边界；凭证离开 URL；错误可分类；消息增量同步。

**动作**：

1. 从 `APIClient` 拆出 `Transport`（URLSession、超时、重试、证书）、`AuthService`（TokenStore、refresh、invalidate）、`Endpoints`（URL/参数构造）。
2. 把 `NetworkContracts` 的类型化视图升级为 `Data/DTO` 的 `Decodable` 结构；**容错下沉到自定义解码策略**（大小写不敏感 key、字符串/数字互转、多套信封包装），保留现有 `ci*` 管线对真实后端漂移的容忍度，而不是退回严格 `Decodable`；`APIClient` 返回 DTO；新增 `Mappers` 转 Domain。
3. Store 改用 Domain 模型；`[String: Any]` 只保留在 `RawPayload`（Dev/RawData 用）。
4. 安全整改：token 从 query 移除（先在一台设备验证服务端接受 header）；PIN 改 body/header；移除 `NSAllowsArbitraryLoads`；加 `PrivacyInfo.xcprivacy`；日志改结构化脱敏。
5. 消息同步：首次 7 天，之后 `startTime=lastSync` 增量；本地消息/行程库；`messageCap` 只影响 UI 展示，不影响同步。
6. 测试：用脱敏抓包做 fixture，覆盖信封解析、字段大小写/类型漂移、401/refresh、超时/重试、错误映射。

**验收**：

- 全仓 `grep` 不再出现 `token=`/`pin=` 拼 URL（调试探针除外，且必须脱敏）。
- `NSAllowsArbitraryLoads` 移除，或有 `NSExceptionDomains` + ADR 理由。
- Store/Features 不再直接持有 `[String: Any]`（raw dump 除外）。
- 新增数据层测试 ≥ 30 个；CI 绿。
- 消息同步在弱网/无网/401 下有测试；30 天全量拉取从主路径移除。

**风险**：服务端可能拒绝 header token / body PIN。**缓解**：先用测试设备抓包验证；不接受则保留 query，但 Transport 层必须保证不记录完整 URL、不缓存、不进入崩溃报告；在 ADR 里记录为例外。

### 批次 3：状态边界与唯一命令路径（4-6 人日）

**目标**：组合根 + 注入 + 单一事实源；控车只剩一个状态机。

**动作**：

1. 新建 `AppEnvironment`；`AppState` + 各 Store 由它构造；删除 `AppStore.shared`、`NavState.shared`、`CommandCenter.shared` 等全局入口。
2. View 改用 `@Environment`；逐 Feature 迁移，先 Map/Control/Charge，再 Vehicle/Trips/Mine/Login。
3. `CommandService` 状态机落地；迁移 `ControlCommandFlow`、`MapQuickCommandMenu`、`EmergencyPanel`、`SiriShortcuts`、`QuickActions`；删除 `ControlStore.sendControlCommand`；所有路径写同一份 `commandHistory`。
4. 持久化：`PreferencesStore` 集中 key；`FileStore` 接管维保照片；`HistoryStore` 迁到文件/SQLite（带版本与迁移）。
5. 修复 `saveCache` 局部刷新清空 `lastMissedSources` 的问题：网络状态由 `AppState` 统一维护，源缺失按“每个源的最后成功时间”计算。
6. 测试：Store 用 fake repository；命令状态机全转移；登出/切车/401 竞态；持久化迁移。

**验收**：

- Features 下 `AppStore.shared`、`APIClient.shared`、`UserDefaults` 均为 0（门禁检查）。
- 全仓只有一个 `CommandService`；`ControlStore.sendControlCommand` 删除；Siri/快捷菜单/应急面板/控制页走同一路径。
- 控车历史只有一处写入；成功率口径统一（建议“已提交/已确认”两态）。
- 新增 State/Command 测试 ≥ 40 个；CI 绿。

**风险**：调用点面大（36 处 `AppStore.shared`、17 处 `APIClient`）。**缓解**：按 Feature 分 commit，每迁一个 Feature 跑一次 build + 测试；保留旧入口一个批次作为转发层，下一批删除。

### 批次 4：Feature 拆分（5-8 人日）

**目标**：页面只做展示与交互，数据/业务下沉到 FeatureModel/Store。

**动作**：

1. 先拆 6 个最大页面：`ChargeView` 555、`HealthDataView` 535、`TripsEventsView` 522、`MapSpineView` 504、`LoginView` 499、`VehicleView` 493。
2. 每个页面拆成：`XxxView`（布局）、`XxxModel`（`@Observable`，状态与意图）、`XxxSection`（局部组件）；数据从 Store/Repository 读，不在 View 里 `Task { await API... }`。
3. 删除页面级重复拉取：`ChargeView.load`、`HealthDataView.load`、`MessagesSection.load`、`VehicleTelemetryView.refresh` 改走 Store/Repository 的统一刷新。
4. 统一加载/错误/空态：`DSLoadingSkeleton`、`DSPlaceholder`、`DSNotice` 的用法收敛；错误文案来自 `AppError`，不拼服务端原文。
5. 行为对照清单：每个页面列出“进入/下拉/切车/无网/401/返回”的行为，逐项对照旧版。

**验收**：

- 新代码 Feature 文件 ≤ 400 行、类型 ≤ 300 行；旧文件分批达标，未达标的写进 `docs/REFACTOR_BACKLOG.md`。
- Features 下 0 处 `Task { await APIClient... }`；0 处 `UserDefaults`。
- 6 个页面有 UI 冒烟测试或截图对比；行为对照清单全过。
- CI 绿；启动/滚动无肉眼可见回归。

**风险**：视觉/交互回归。**缓解**：先截图基线；每拆一个页面做一次真机/模拟器走查；行为变更单独提交。

### 批次 5：设计系统、可访问性、性能（3-5 人日）

**目标**：设计系统单根；大字号/VoiceOver 达标；性能有预算。

**动作**：

1. DesignSystem 单根：Tokens/Components/Charts 全部在 `DesignSystem/`；删除顶层 `Design/` 残留；`design.py`/`spacing.py` 更新路径。
2. Dynamic Type：移除数字字体 1.3x 封顶；用 `ViewThatFits`/`minimumScaleFactor`/可换行布局替代固定高度；关键页面在 XXXL 下走查。
3. 可访问性：19 个零 accessibility 修饰符的 Feature 文件逐个补（含 `HomeMode`）；`DSSwipeStrip` 加 `accessibilityAdjustableAction`；地图加“元素列表/焦点顺序”；对比度用工具校验玻璃层。
4. iPad 决策落地：保留则做 regular size class 布局（侧栏/双栏）；不保留则改 iPhone-only，删多窗口声明与 `openWindow`，同步 README/隐私页。
5. 性能：`PollingPolicy` 接入 scenePhase；消息增量同步；照片文件化；启动并行；加 signpost 与基线（冷启动、首屏、滚动、静止请求数）。
6. 本地化：若只做中文，明确写入 ADR，保留内联文案但集中到 `Copy` 命名空间；若要做多语言，抽 `Localizable.strings`。

**验收**：

- 设计系统只有一个根；`design.py`/`spacing.py`/`glass.py` 绿。
- 关键 8 个页面在 XXXL 字号下无裁切、无重叠；VoiceOver 能完成“看车况→控车→看充电→看行程→退出登录”。
- 冷启动到可交互 ≤ 1.5s（基线设备）；静止请求 ≤ 1 次/5 分钟；维保照片不再进 UserDefaults。
- 性能基线写入 `docs/PERF.md`；CI 不受影响。

**风险**：视觉变化需要产品确认。**缓解**：a11y/性能改动单独分支，截图对比；视觉变更逐项确认。

### 批次 6：CI、文档、清理（2-3 人日）

**目标**：把“能长期保持”的机制补齐。

**动作**：

1. CI 固化：static-gate（Linux）+ macOS build+test 同一 job；测试失败阻断；覆盖率报告；缓存 XcodeGen/DerivedData。
2. SwiftLint 决策：要么接入 CI 并修配置（`line_length` 与 `check_style` 统一、阈值合理），要么删除 `.swiftlint.yml` 与 `build.sh` 的 lint 步骤，只保留 `check_style`；不要两套尺子。
3. 文档：`docs/README.md` 索引；`REFACTOR_SUMMARY.md`/`REDESIGN-STATUS.md`/`HANDOFF.md` 归档到 `docs/archive/`，新决策写 ADR；根 README 写清楚项目、构建、目录、测试。
4. 清理：删除死代码/死 key（如 `cacheStorageKey`、`cardOrder` 的未接线部分）；删除本地杂物（日志/抓包/`conversation.md` 已在 gitignore，但工作区仍建议移走）；空目录清理。
5. 隐私与发布：`PrivacyInfo.xcprivacy`、版本号/CHANGELOG、Release 说明、侧载校验清单。
6. 回归：全量手测清单 + 关键路径 UI 测试；更新审计记分卡。

**验收**：

- CI 每次 push 跑 static-gate + build + test，全绿；测试失败阻断合并。
- 覆盖率：Domain/Data ≥ 70%，整体 ≥ 50%（首年目标；可按实际调整）。
- `docs/README.md` 能索引所有文档；历史文档已归档；根 README 不再是 11 字节。
- 工作区无未跟踪杂物；`git status` 干净。
- 审计记分卡八项均 ≥ 8，或未达标项有明确 backlog。

## 4. 每批统一验收标准（Definition of Done）

每一批都必须满足：

1. **可编译**：CI 的 macOS build 绿；本地无法编译时，以 CI 为准，且 CI 必须跑测试。
2. **可测试**：新增/修改的逻辑有测试；测试在 CI 跑；失败能定位到文件/用例。
3. **可门禁**：现有 34 条（33 条 Python + `check_style.js`）全绿；新增 3 条边界门禁（nosingleton/nodirectdata/notypedict）后共 37 条全绿。
4. **可回滚**：一个批次一个 PR/merge commit；回滚不影响上一批。
5. **行为不变**：结构批次附“行为对照清单”；行为变更单独标注、单独验收。
6. **无新增债务**：不新增 `static let shared`、不新增 `[String: Any]`、不新增 View 直连网络/UserDefaults、不新增 `try!`/`as!`、不新增无理由 `@unchecked Sendable`。
7. **文档同步**：目录/架构/ADR/README 与代码一致；不把解释写进 Swift 注释。

## 5. 红线

1. **结构批次不改行为**。任何用户可见变化必须单独提交、单独验收；需要时加 feature flag。
2. **不新增全局单例**。`static let shared` 只允许出现在 App/组合根；新增需 ADR 批准。
3. **Features 不直连数据层**。禁止 `APIClient`、`UserDefaults`、`AppStore.shared`、`Keychain` 直接出现在 Features。
4. **Domain/State/Features 不出现 `[String: Any]`**。字典只允许在 Data 解码、`RawPayload` 调试转储。
5. **凭证不进 URL/日志**。token、PIN、手机号、VIN、车牌不得出现在 URL query、日志、崩溃报告、用户可见文案。
6. **不关闭 ATS 全局开关**。需要例外时用 `NSExceptionDomains` + ADR；不允许 `NSAllowsArbitraryLoads: true`。
7. **不引入第三方依赖**，除非用户明确批准；优先系统框架。
8. **不删除功能/入口/用户数据**，除非用户确认；迁移必须保留旧数据至少一个版本，可回滚。
9. **不写代码注释**。决策写 `docs/ADR/`；代码靠命名与类型自解释。
10. **不用 `try!`/`as!`/无理由 `@unchecked Sendable`**；并发边界用 `actor`/`@MainActor`/`Sendable` 明确表达。
11. **文件预算**：新 Feature 视图 ≤ 400 行、类型 ≤ 300 行；旧文件分批拆，未达标进 backlog。
12. **性能预算**：冷启动 ≤ 1.5s、静止请求 ≤ 1 次/5 分钟、图片不落 UserDefaults、消息增量同步；超预算需 ADR。
13. **CI 不绿不合入**；测试失败、门禁红、编译警告新增（在开启 warnings-as-errors 后）都阻断。
14. **每批一个可回滚单元**；不把多个批次混在一个巨大 commit 里。

## 6. 需要用户拍板的事

以下 6 件事会改变方案范围/成本，开工前需要明确：

### 6.1 CI 测试预算

现状：单元测试 job 因 macOS 10 倍计费被删除。方案建议：**同一个 macOS job 里 build + test**（不新增 runner），每次 push 跑；如果预算仍不可接受，退化为“main 每次 + PR 手动 + nightly”。

请拍板：A. 每次 push 都跑（推荐）；B. 仅 main/nightly；C. 仅发版前跑。

### 6.2 服务端契约能否调整

需要验证：token 能否只走 `Authorization` header、PIN 能否走 body/header。若服务端不接受，方案保留 query，但必须加 Transport 层禁日志/禁缓存，并记录为例外。

请拍板：是否允许用一台测试设备做抓包验证，以及是否接受“服务端不接受时保留 query + 补偿措施”。

### 6.3 iPad 是否真实需求

现状：`TARGETED_DEVICE_FAMILY: 1,2`、多窗口已声明、`openWindow` 已接线，但布局基本是手机拉伸，注释还写着“只有手机单窗口”。

请拍板：A. 保留 iPad，投入自适应布局；B. 改为 iPhone-only，删除多窗口声明与入口（成本更低，一致性更好）。

### 6.4 iOS 26 最低版本

现状：`deploymentTarget iOS 26.0`，只能用最新系统。若可降到 iOS 18，设备覆盖更广、部分 API 更成熟，但需要替换 iOS 26 专属 API。

请拍板：A. 保持 26.0；B. 降到 18.x；C. 其他。

### 6.5 控车“成功”的产品定义

现状：三条路径分别把“服务端受理”和“车端终态”当成功，历史成功率口径不一。

请拍板：统一为哪种：A. 服务端受理即成功（快，但可能车端失败）；B. 车端终态才成功（准，但最多等 60 秒）；C. 两态展示“已提交/已确认”（推荐，信息最完整）。

### 6.6 数据迁移与文档清理

现状：维保照片 base64 在 UserDefaults、历史 JSON 在 UserDefaults；16,341 行历史文档；根目录有抓包/日志/会话记录（已 gitignore）。

请拍板：A. 允许一次性迁移照片/历史到文件/SQLite（保留旧数据一个版本）；B. 只迁移新数据，旧数据保留只读；C. 不迁移。文档：是否允许把 `REFACTOR_SUMMARY.md`/`REDESIGN-STATUS.md`/`HANDOFF.md` 归档到 `docs/archive/` 并新建 ADR 索引。

## 7. 度量与目标

### 7.1 记分卡目标

| 维度 | 当前 | 目标 |
|---|---|---|
| 架构分层 | 4 | 8 |
| 状态管理 | 3 | 8 |
| 数据层与网络 | 4 | 8 |
| UI 与设计一致性 | 7 | 9 |
| 性能 | 4 | 8 |
| 可访问性 | 5 | 8 |
| 测试与 CI | 3 | 8 |
| 工程化配置 | 5 | 8 |

### 7.2 可量化指标

- `static let shared`：Features/State 中 0；全仓只允许组合根与系统级无状态工具。
- Features 中 `APIClient`/`UserDefaults`/`AppStore.shared`：0。
- Domain/State/Features 中 `[String: Any]`：0（Data/RawPayload 除外）。
- 控车路径：1 个 `CommandService`；1 个历史写入点；1 个 pending 恢复点。
- 测试：≥ 200 个；Domain/Data 覆盖率 ≥ 70%；整体 ≥ 50%；CI 必跑。
- 启动：冷启动到可交互 ≤ 1.5s（基线设备）。
- 网络：静止 ≤ 1 次/5 分钟；消息增量；无 30 天全量主路径。
- 存储：UserDefaults 单文件 < 1MB；照片/历史不在 UserDefaults。
- 可访问性：关键 8 页 VoiceOver 全流程；XXXL 无裁切；对比度 ≥ 4.5:1。
- CI：static-gate + build + test ≤ 15 分钟；失败可在日志定位到用例。

## 8. 风险与应对

| 风险 | 概率 | 影响 | 应对 |
|---|---|---|---|
| 服务端不接受 header token/body PIN | 中 | 安全整改退回补偿方案 | 先抓包验证；保留 query 时加 Transport 禁日志/禁缓存；ADR 记录 |
| 大重构期间 CI 长时间红 | 中 | 阻塞合并 | 每批小步；先补特征测试；保留旧入口转发层 |
| 视觉回归 | 中 | 用户可见 | 截图基线；逐页走查；a11y/性能改动单独分支 |
| iPad/iOS 版本决策反复 | 中 | 返工 | 第 0 批拍板；写进 ADR，后续不反复 |
| 数据迁移丢用户照片/历史 | 低 | 高 | 迁移前备份；双写一个版本；可回滚；只读旧数据兜底 |
| macOS CI 额度不足 | 中 | 测试不能常跑 | 同 job build+test；main/nightly 降级；本地 Linux 容器跑 Domain 测试 |
| 33 条自制门禁维护成本 | 中 | 拖慢改动 | 保留高价值门禁；合并/删除低价值；新增 3 条边界门禁 |

## 9. 开工顺序建议

1. 用户拍板第 6 节的 6 件事（尤其 CI 预算、iPad、控车成功定义）。
2. 批次 0：确认 CI 绿 + 测试接回 CI + 特征测试。
3. 批次 1：源码根收口（低风险、立刻降低认知负担）。
4. 批次 2：数据边界（安全 + 类型化，收益最大）。
5. 批次 3：状态边界 + 唯一命令路径（核心）。
6. 批次 4：Feature 拆分（工作量最大）。
7. 批次 5：设计/无障碍/性能（收尾）。
8. 批次 6：CI/文档/清理（固化）。

每批结束更新 `docs/REFACTOR_AUDIT_2026-12-02.md` 的记分卡与 `docs/REFACTOR_BACKLOG.md` 的未达标项；不带病进入下一批。
