# ADR-0004：CI 测试预算 —— 纯函数测试 per-push，全量 App 测试仍每周

- 日期：2026-12-14
- 状态：已决（默认选择，待用户确认）
- 关联：审计 12-04 §7 决策 6.1、§4.1、§6.2 第一批第 4 项；记分卡 `tests_on_push`、`test_count`

## 背景

审计 §7 的 6.1 一直待定：**CI 测试预算**怎么花。现状是：

- 触发：工作流 `on: push` + `schedule: cron '0 3 * * 1'`（每周一 03:00）。
- job：`static-gate`（ubuntu，10 分钟，每次 push 跑 45 条门禁）、
  `build-unsigned-ipa`（macOS，20 分钟，每次 push）、
  `unit-tests`（macOS，30 分钟，**只**在 schedule / workflow_dispatch 跑）。
- 测试：88 个用例，**全部**在 `CarKeeper/Tests/PureLogicTests.swift` 一个文件里
  （934 行，18 个测试类）。

也就是说：**push 上跑的东西里一行测试都没有**。
一个把纯函数改坏、但没碰编译的提交，会在 macOS runner 上被跑出来 —— 如果有人等到周一。
而周跑的 `unit-tests` 是**唯一一个**真正跑测试的地方。

审计 §4.1 的判断：「测试在，但不在关键路径上」。

审计给的建议是：纯函数测试上 ubuntu（零成本），全量周跑（现状）。

## 决策

**采纳审计的建议**，具体分三步：

1. **纯函数测试抽成 Swift Package**，放在仓库根的 `Packages/CarKeeperCore/`：
   `swift test` 在 ubuntu 上跑，**每次 push** 都跑。
   放 Package 而不是留在 App target 里，是因为 Package 在 ubuntu 上不需要
   UIKit/SwiftUI、不需要模拟器、不需要签名 —— 它只要是**平台无关**的代码。
2. **App target 里的测试仍每周跑**（`unit-tests` job 不动）。
   理由：App target 的测试要起模拟器、要编整个 App，成本是 Package 的几十倍；
   而它的价值在于「真机上真能跑」这件事本身。
3. **先搬依赖最少的**。搬的判据是：被测代码不依赖 `AppStore` / `APIClient` /
   `@State` / 任何 UI 框架 —— 依赖了就搬不动（Package 不能 import App target，
   只能把被测源码本身复制或移进 Package）。

**预算约束**（写进这条 ADR，因为它决定了以后能加什么）：

| 用途 | runner | 预算 |
|---|---|---|
| 静态门禁 | ubuntu | 每次 push，≤10 分钟（现在 45 条，秒级） |
| 纯函数测试 | ubuntu | 每次 push，≤5 分钟 |
| 无签名构建 | macOS | 每次 push，≤20 分钟 |
| App 单元测试 | macOS | 每周一次，≤30 分钟 |

macOS runner 的额度按 10 倍计费，所以**macOS job 的数量与时长是这个项目的
真正稀缺资源**。一切「要不要加测试」的讨论，最终都应该落到这句话上。

## 取舍

- **放弃「全部测试都上 Package」**。有些测试必须跑在 App target 里
  （涉及 `@Observable`、持久化、UI 行为）。硬搬会得到一个要靠 `#if canImport(UIKit)`
  分叉的 Package —— 那种分叉会让「Package 里跑的」与「App 里跑的」变成两套代码。
- **放弃「push 上跑全部 App 测试」**。成本是 macOS 额度的数十倍，
  而纯函数测试能挡住大部分回归（这批测试测的正是解析、合并、评分这些纯逻辑）。
- **代价**：Package 里的被测代码要**从 App target 里搬出去**，
  App target 那边就不能再引用它们（否则就是两份）。这会牵动 `project.yml`
  的 sources 声明 —— 与 ADR-0001 同样的纪律：**搬完必须复核参与编译的文件集合**。
- **未决的部分**：哪些测试类先搬，取决于「被测代码是否平台无关」这一条逐个核对，
  那是实施细节，不是决策。

## 后果

- 记分卡 `tests_on_push` 0 → 1（达标）。
- 回归从「最长等一周」变成「最长等一次 push」。
- 新增的 Package 与 App 工程并存 —— `scan/paths.py` 会盯住「磁盘上有 Swift 文件
  但不在任何 target 的 source 之下」这一类漂移，所以新增目录必须同时进
  `project.yml` 与 Package 的 `Package.swift`。

## 第一条证据（2026-12-14）

本 ADR 写下当天，第一次用 `workflow_dispatch` 跑完整 CI（含单元测试），
就抓到 **测试套件是红的**：

- `BodyStateTests.testUnsupportedWindowsDoNotCountAsAbnormal` 失败：
  期望摘要 `"--"`，实际 `"全部正常"`。
- 根因是一处真实的展示 bug：`ControlBody` 的灯光循环里
  `let x2 = k2.map { num($0) }` 得到的是 `Int??`，
  而 `x2 == nil` 只判外层 —— 于是「有第二个候选键但两个键都没有值」时
  **不会跳过**，导致 5 个灯光行（前雾灯/后雾灯/示廓灯/左右转向灯）永远凭空出现，
  页面上永远显示「全部关闭」，摘要也永远不可能是 `"--"`。
  这与项目里「没有证据就不要下肯定句」的规矩（见 `closedSummary` 的注释）
  正好相反。
- 这个红已经存在 **11 天**（自 2026-12-03 起），因为测试只每周一跑一次，
  而周跑的红没有人在看。

这就是「测试不在关键路径上」的真实代价：不是「测试写得不好」，
而是**测试红了也没人知道**。ADR 的这一条比任何论证都有说服力。

修复：`k2.map` → 显式 `if let k2`，并补两条回归用例
（`testNoLampRowsWithoutLampData` / `testLampRowAppearsWhenOnlyAlternateKeyExists`）。

## 可逆性

完全可逆：Package 是独立目录，从 `project.yml` 删掉 source 引用即可；
代价是测试又回到「只在周一跑」。

## 验证

- CI：新增 ubuntu job，push 触发，跑 `swift test`。
- 本地：没有 Swift 工具链，**本地验不了 `swift test`** ——
  这条只能由 CI 证。这一点必须写清楚，不能假装本地能跑。
- 记分卡 `tests_on_push` 从 0 变 1，是这条 ADR 落地与否的客观标记。
