# ADR-0017：数据边界用 FlexObject 容错容器，而不是严格 Decodable

- 日期：2026-12-15
- 状态：已决
- 关联：`CarKeeper/CarKeeper/Models/FlexObject.swift`、`CarKeeper/CarKeeper/Models/NetworkContracts.swift`、`CarKeeper/CarKeeper/Models/ApiModels.swift`、`Packages/CarKeeperCore/Tests/FlexObjectTests.swift`、`scan/notypedict.py`

## 背景

审计 §3.3 有一条被反复验证过的纠正：**不能把 `[String: Any]` 换成严格 `Decodable`**。
真实后端有三类漂移，都出现在抓包里：

- 大小写混用：`Code` / `code`、`CARID` / `carId`、`HandleStatus` / `handleStatus`；
- 同字段时而字符串时而数字：`"2000"` vs `2000`、`"66.5"` vs `66.5`、
  `"true"` vs `true`、`"0"` vs `0`；
- 信封多套包装：`data` / `result` / `entity` / `row` / `body`。

严格解码会在**每一个真实响应边界**上抛错 —— 那不是更严格，是更脆。

而这个工程其实**已经有**一套成熟的容错取值器：`Models/ApiModels.swift` 的
`ciPick` / `ciString` / `ciNumber` / `ciNumberInt` / `ciBool` / `ciArray` / `ciObject`
（300 处调用点，48 处用多别名数组表达大小写混用）。它们的问题只是：
**容错能力停留在「取值」这一步，字典本身没有类型**。

于是 `[String: Any]` 长期住在 Models / Services / Stores / Features 四层里
（记分卡 `typedict_total` = 179，权重 2.0 —— 数据层最大的杠杆）。

## 决策

1. **新增 `FlexObject`（`Models/FlexObject.swift`，进 Swift Package sources）**：
   一个类型化的容错容器，语义与 `ci*` 家族逐条对齐 ——
   大小写不敏感、NSNull 当缺失、字符串/数字/布尔互转、别名列表按序尝试。
   取键规则是**确定性**的：精确键优先；大小写兜底时把候选按字典序排序再取第一个
   （Swift Dictionary 的遍历顺序是哈希序 —— 不排序就意味着同一份报文两次读可能不同结果）。
2. **`NetworkContracts.swift` 的 14 个 `CA*` init 全部改成收 `FlexObject`**
   （`init?(_ o: FlexObject)`），字段取值从 `ciString(dict, [...])` 换成
   `obj.string("...")`。容错语义不变，形状变类型化。
   `caDoubleArray` 原地消失（`FlexObject.doubleArray` 就是它）。
3. **全部 49 处调用点同批迁移**（AppStore / ViewModels+* / Stores / ControlView /
   Package 测试）。审计复核员点名的前提就在这里：**保留旧的 `init?(dict:)` 重载
   等于收益归零** —— 字典类型会继续留在调用点上。
4. **`FlexObject` 自己的 6 处 `[String: Any]` 如实进棘轮基线**：
   那是「协议的形状」，不是「App 的形状」，与门禁的判据一致
   （字典只允许出现在数据层的解码容器与调试页的原始转储里）。

## 取舍

- **为什么不直接把 `ci*` 家族改成吃 `FlexObject`**：那会让 300 处调用点全部改写，
  其中一半在 Services/Features 的热路径上；本轮只让 14 个 DTO 走新容器，
  其余调用点保留 `ci*` —— 两套取值器并存是过渡期的正常状态，
  但**不能并存太久**：下一批要么把 `ci*` 也迁到 FlexObject，要么明确写下
  「`ci*` 只服务原始转储路径」。
- **为什么不直接换成 `Decodable`**：见背景 —— 会在真实响应边界抛错。
- **为什么容器放在 Models 而不是 Data 层**：这个工程没有 Data 层；
  `Models/` 是协议形状的家（`NetworkContracts.swift` 也在那里）。
- **为什么 `FlexObject` 里的 `[String: Any]` 不算债**：它就是协议的形状。
  门禁的判据允许数据层容器用字典 —— 这 6 处如实记账，是让基线能说真话。

## 后果

- 记分卡：`typedict_total` 179 → 170，数据层维度 6.64 → 6.83。
- 棘轮：`notypedict` 的 `NetworkContracts.swift` 条目 15 → 0（整键消失）。
- `NetworkContracts.swift` 里的 14 个 DTO 仍然只建模 App 真正读的字段 ——
  这份「只建模用得到的部分」的取舍没有变（见该文件头部说明）。
- Package 里多了 15 个容错特征测试（大小写混用 / 数字字符串混用 / null / 缺字段 /
  别名列表 / 数组里混入非字典项），它们在 ubuntu 的 `pure-tests` 上跑。

## 可逆性

- 纯代码改动，回滚即回到 `ci*` 家族（那 14 个 DTO 的取值语义一字未变，
  所以回滚只影响形状，不影响行为）。
- `FlexObject` 的取键规则一旦被更多地方依赖就不好改 ——
  确定性排序那条尤其要留意（它与 `ciPick` 的「哈希序最后一个赢」不同，
  但 `ciPick` 的那个行为本身就是不确定的）。

## 验证

- `python scan/all.py`：49 条门禁全绿（`notypedict` 基线同步收缩）。
- `packages/CarKeeperCore/Tests/FlexObjectTests.swift`：15 个容错用例。
- CI：`pure-tests`（ubuntu，`swift test`）与 `build-unsigned-ipa`（macOS）都跑。
- **真机抓包回归（未做）**：这套容错语义来自 2026-09-22 的抓包，
  但没有对着新抓包重跑过解析层 —— 记在这里而不是假装验过。
