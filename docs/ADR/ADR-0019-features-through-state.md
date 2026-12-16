# ADR-0019：Features 不再直连传输层，读路径与登录路径都走状态层

- 日期：2026-12-16
- 状态：已决
- 关联：`CarKeeper/CarKeeper/AppStore.swift`、`CarKeeper/CarKeeper/Stores/DevStore.swift`、`CarKeeper/CarKeeper/Stores/TripStore.swift`、`CarKeeper/CarKeeper/Models/MessagePolicy.swift`、`CarKeeper/CarKeeper/Models/MessageFeed.swift`、`CarKeeper/CarKeeper/Models/ControlTaskStatus.swift`、`CarKeeper/CarKeeper/Services/API.swift`

## 背景

审计写的方向是 **Features → State → Data**：界面只该说「我要看车况」，
不该知道车况是从哪个端点来的、也不该自己决定缓存写在哪。代码里当时是另一回事：

1. 记分卡 `features_apiclient` 记着 **26 处** `APIClient` 出现在 Features 里。
   十个 Feature 文件各自 `APIClient.shared.getXxx(...)`，然后自己
   `store.saveCache(["x": v], generation: gen)` —— 端点名、缓存键名、代际校验
   这三件事散在十个界面里，写错一个键名就是一次静默的空缓存。
2. 登录页同理：图形验证码、短信验证码、登录三步都从视图直达传输层。
   同一文件里还写着 `AppStore.shared`（记分卡 `features_appstore` 的 14 处里占 8 处）。
3. Dev 的「消息自检」页直接用 `APIClient.MessageProbe`（传输层的嵌套类型）
   和 `APIClient.messageWindows(...)`（传输层的窗口策略），页面自己算窗口、自己发请求。
4. 消息这条链上，`MessageItem` / `MessageDecoder` / `MessageClassifier` /
   `MessageGrouping` / `MessageReadState` 这五个**纯领域类型**住在
   `Features/Trips/MessageFeed.swift` —— 一个 Features 目录下的文件里没有任何 View。
   于是「状态层把解码结果给界面」这件事做不到：解码器在 Features 里，
   状态层引用它就是反向依赖。

## 决策

1. **AppStore（协调者）接管单源刷新**：新增 `refreshCharge` / `refreshControl` /
   `refreshCheck` / `refreshLocation` / `refreshPm25` / `refreshMessages`。
   每个方法自己取代际、发请求、写缓存（含离线与缺源判定）；视图只说「刷新一下」。
2. **状态层不回吐裸字典**：刷新方法返回类型化 DTO
   （`CAChargeInfo` / `CAControlStatus` / `CACarLocation`），
   控车结果查询返回新的 `ControlTaskStatus`（状态/描述/处理码/完成时间/是否被拒）。
   原始字典只活在传输层与状态层的内部。
3. **登录三步走 AppStore**：`requestCaptcha` / `sendSmsCode` / `login`；
   登录页同时改用 `@Environment(AppStore.self)`，不再写 `AppStore.shared`。
4. **消息领域类型搬进 Models**：`MessageFeed.swift` 用 `git mv` 移到
   `Models/MessageFeed.swift`（纯移动，内容不变）。`TripStore` 提供解码后的
   `messages`；`AppStore.refreshMessages()` 直接返回 `[MessageItem]`。
5. **消息窗口策略独立成 `Models/MessagePolicy.swift`**：天数、切片长度、条数上限与
   窗口切分从 `APIClient` 搬出来，传输层与界面读同一份常量。
   该文件与 `MessageProbe.swift` 进 Swift Package —— 纯函数，ubuntu 每次 push 跑测试。
6. **Dev 自检走状态层**：探针类型 `MessageProbe` 搬到 Models，
   `Stores/DevStore.swift` 提供 `probe(...)`，页面用 `store.dev.probe(...)`，
   窗口用 `MessagePolicy.windows(...)`。

## 取舍

- **端点知识没有消失，只是集中了**：`AppStore` 现在知道每个源对应哪个接口。
  这是刻意的 —— 同一份知识散在十个视图里会各自漂移，集中在一处才有唯一真值。
- **`ControlTaskStatus` 固化字段集合**：服务端加字段不会自动透传，
  要显式加进这个类型。好处是界面拿到的永远是类型化字段，坏处是多一次同步。
- **消息解码器搬进 Models**：Features 不再自己解码，代价是页面少了一层自由度
  （不能再随手传一个原始数组进来渲染）。
- **Dev 自检不再随手可达**：自检页现在要经状态层，调试时多一跳。

## 后果

- 记分卡：架构分层 **7.17 → 8.72**（`features_apiclient` 26 → 0，
  `features_appstore` 14 → 6）；数据层与网络 **6.75 → 6.78**
  （`typedict_total` 170 → 168）；状态管理 **7.11 → 7.13**（`store_files` 6 → 7）；
  测试与 CI **8.93 → 9.11**（`test_count` 158 → 170，`store_network_tests` 31 → 40）。
  总分 **65.15 → 67.13**。
- 门禁白名单随之收缩：`nodirectdata` 19 → 8，`notypedict` 32 → 30；
  `nocomments` 仍是 94（`MessageFeed.swift` 搬家，其条目随路径改名，条数不变）。
- 新增 23 个纯函数测试（`MessagePolicy` 12 + 边界 DTO 11），
  在 ubuntu 的 `swift test` 里每次 push 跑。

## 可逆性

- 每处改动都能单独回退：AppStore 的新方法只是把视图里原有的三行搬到一处，
  回退即恢复原调用点。
- `MessageFeed.swift` 的搬家是 `git mv` 纯移动，回退即移回；
  若要同时回退基线路径改名，把 `scan/ratchet.json` 里那条 key 改回即可。

## 验证

- `python scan/all.py`：49 条门禁全绿。
- `python scan/scorecard.py`：八维全部不退步，总分 67.13。
- 新增测试由 ubuntu 的 `swift test` 每次 push 执行；App 的编译与 UI 测试只有
  CI 的 macOS runner 能验。
