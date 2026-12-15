# ADR-0016：组合根 —— 依赖在 AppEnvironment 装配，视图从环境拿

- 日期：2026-12-15
- 状态：已决
- 关联：`CarKeeper/CarKeeper/AppEnvironment.swift`、`CarKeeper/CarKeeper/CarKeeperApp.swift`、`CarKeeper/CarKeeper/Features/`、`scan/scorecard.py`、`scan/nodirectdata.py`

## 背景

这个工程里有 **28 处** `store = AppStore.shared` 这样的存储属性：

- 21 个 Features 文件的样板声明（`BatteryDetailView` / `ChargeView` / `CommandCenter` /
  `ControlView` / `HealthDataView` / `MineView` / `TripsEventsView` / `VehicleView` …）；
- `MapSpineView` 与 `MapShellView` 各一处；
- `MapSpineData.build()`（静态方法）、`SiriShortcuts.swift`（AppIntents 入口）、
  `Services/RefreshLoop.swift` 两处、`CarKeeperApp` 一处。

每个视图自己去够那个全局实例。病根不是「单例多」，而是**没有组合根**：
没有一处地方负责把依赖装配起来，于是每个类型都得自己去找那个全局对象 ——
于是它既没法被替换（预览 / 测试 / 离线态），也没法说清自己依赖了谁。
依赖关系只存在于某个 `.swift` 文件的某一行里。

审计把这一条记在「架构分层」维度（指标 `features_appstore`，权重 1.5）。

## 决策

1. **组合根是 `AppEnvironment`**（新文件 `CarKeeper/CarKeeper/AppEnvironment.swift`）：
   它持有 `store` / `nav` / `api` 三样东西，是全工程唯一「点名」这些实例的地方。
2. **App 层负责注入。** `CarKeeperApp` 持有 `env`，在 root 的 `Group` 上
   `.environment(env.store)` —— 四个分支（启动页 / 引导页 / 地图壳 / 登录）全覆盖；
   `.environmentObject(env.nav)` 保持挂在地图壳上（只有那一支在用）。
3. **视图层改成从环境取。** `@Environment(AppStore.self) private var store` ——
   **属性名不变**，所以调用点一行都不用改：这次改的是「依赖从哪来」，不是「怎么用」。
4. **静态上下文是例外。** `MapSpineData.build()` 改成 `build(store:)`，
   由调用方把 store 传进去 —— static 上下文里读不到环境。
5. **AppIntents 是例外。** `SiriShortcuts.swift` 的 `SiriCarController` 保留
   `AppStore.shared` —— AppIntents 的 `perform()` 没有 SwiftUI 环境。
6. **Services 层是例外。** `Services/API.swift` / `KeepAwake` / `RefreshLoop`
   在视图树之外，读不到环境；它们要改成注入是另一批（连带 26 处 `APIClient` 直连）。

## 取舍

- **为什么组合根这一批只「点名」实例，不自己 new**：`AppStore` 的单例还被
  Services 层直接用着。组合根如果自己 `AppStore()`，那三处会拿到**另一个实例** ——
  比现在更糟。所以本批只把「谁拥有这些实例」写在一处；真正的构造留到
  Services 也注入之后（那时 `AppStore.shared` 才能退休）。
- **为什么用 `@Environment(AppStore.self)` 而不是 `@EnvironmentObject`**：
  `AppStore` 是 `@Observable`（Observation 框架）。类型化的 `@Environment`
  只跟踪真正被读到的属性；`@EnvironmentObject` 会让整棵子树在 store 的任何变化时都重绘。
- **为什么属性名不改**：23 处样板替换之后，方法体应该一行都不动 ——
  这样 diff 只剩声明行，出错时一眼能看出是「依赖来源」变了还是「用法」变了。
- **为什么 NavState 暂时不动**：`NavState` 是 `ObservableObject`（不是 `@Observable`），
  而且被 `AppStore.logout()` 与 `QuickActions` 直接碰过；换注入方式要另开一步。

## 后果

- 视图不再自己找全局实例：预览与测试可以把替身塞进 `AppEnvironment`
  （它的 init 带默认参数，这就是那个缝）。
- `features_appstore`（记分卡，权重 1.5）会随着样板被换掉而下降，
  `nodirectdata` 的棘轮基线同步收缩（两条门禁的账本必须一起更新，否则基线过期会报红）。
- **一处运行时风险**：`@Environment` 读不到对象会崩。所以注入点必须盖住整棵视图树 ——
  root 的 Group 覆盖四个分支；AppIntents 与 Services 不在视图树里，已单列为例外。
- 预览（`#Preview`）如果渲染到读 store 的视图，需要自己注入一个环境，
  否则预览会崩 —— 这一批会顺手把受影响的预览补上。

## 可逆性

- 组合根、注入点、23 处样板替换分成独立提交，每一步都能单独回滚。
- 回滚的代价是「视图又自己摸全局实例」，没有数据迁移、没有用户可见变化。

## 验证

- `python scan/all.py`：本地门禁全绿（`nodirectdata` / `nosingleton` 基线随改动收缩）。
- 记分卡：`features_appstore` 下降，架构分层维度分数上升。
- 编译与运行：CI 的 `build-unsigned-ipa` + `pure-tests`；真机走查登录 → 地图 → 控车主链路。
