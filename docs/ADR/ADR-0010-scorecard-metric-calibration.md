# ADR-0010：记分卡与 a11y 判据的口径校准 —— 指标必须说真话

- 日期：2026-12-14
- 状态：已决
- 关联：`scan/scorecard.py`、`scan/_ratchet.py`、`scan/zeroa11y.py`；ADR-0002、ADR-0003、ADR-0009

## 背景

六杠杆深挖的复核逐条对照源码后发现，记分卡有四处的**取数口径与事实不符**
——不是分数算错，是**量错了东西**：

| 指标 | 原口径 | 问题 |
|---|---|---|
| `perf_markers` | 正则只认 `historyQueue\|persistQueue\|backgroundWrite\|writeQueue` | 后台持久化实际用的是 `Services/HistoryStore.swift:31` 的 `saveQueue`（`saveQueue.async` 在 `:99`）——已经落地却没被计入，5/6 是漏记 |
| `a11y_adr` | ADR 文本里出现「可访问性」/「a11y」/`scaledSize` 任一即计数 | `ADR-0003`、`ADR-0008` 只是顺带提词就被计成 2 分；而真正该记录的 `scaledSize` 取舍（审计 §4.3）反而没人写 |
| `tests_on_push` | 正则抓 `unit-tests` 这个 job 名的 `if:` | 改个 job 名就能绕过；新加的 per-push 测试 job 只要不叫 `unit-tests` 就永远计 0 |
| `test_count` | 只读 `CarKeeper/Tests/PureLogicTests.swift` | 将来把测试搬进 Swift Package 后，包里的测试不计入 |
| `max_sleep_ms` | 扫全仓的 `Task.sleep` | 指标写「启动路径」，量的却是全仓；`LoginView`/`RefreshLoop` 的 1 秒不在启动路径上 |
| `zero_a11y_files`（`_collect_zero_a11y` 与 `m_zero_a11y_files`） | Features 下「文件名匹配到 accessibility 字样」的文件数 | 范围里混进了 **9 个不是 View 的文件**（`CommandCenter`、`ControlBody`、`HomeMode`、`MapCameraFollow`、`MapSpineData`、`MessageFeed`、`QuickActions`、`SiriShortcuts`、`ControlCommandFlow`）——它们没有可访问性修饰符的落点，给它们补标签是凑数，不给又永远红 |

前四条已在 Batch 0 修正；`zero_a11y_files` 的范围收窄（只计声明了 `: View` / `: SwiftUI.View`
的文件）在 Batch 2 的 a11y 补齐之后落地。**口径变更是分数变化的理由，
必须留痕**，否则外人看到分数变化会以为是「代码变好了」。

## 决策

1. **`m_perf_markers`**：后台持久化的正则会补上 `saveQueue`
   （`HistoryStore.swift` 里就是这个名字）。→ `perf_markers` 5 → 6（真实反映）。
2. **`m_a11y_adr`**：只看 ADR 里有没有明确写 `scaledSize` 的取舍记录
   （`ADR-0009` 写了取舍，`ADR-0010` 在描述口径时也提到）。→ 计数仍为 2，
   但这两处都是真实提到 `scaledSize`，不再是关键词碰巧命中。
3. **`m_tests_on_push`**：不再按 job 名抓。改成解析工作流：只要存在一个
   **能在 push 上执行**且**真的跑测试命令**（`xcodebuild test` 或 `swift test`）的 job，
   就算 1；并在 Batch 1 引入 `pure-tests`（ubuntu，`swift test`）之后从 0 变 1。
4. **`m_test_count`**：统计 `CarKeeper/Tests/**/*.swift` 与 `Packages/**/Tests/**/*.swift`
   里 `func test...` 的并集（按函数名去重）——包里的测试不能不计。
5. **口径变更的基线处理**：凡是**指标定义本身**变了（不是代码变好）的情形，
   在确认「其余指标没有任何退步」之后用 `--seed` 重建 `scan/ratchet.json` 的
   `scorecard` 段（与 ADR-0002 的「`--update` 只收缩不扩张」不冲突：
   那是「同一口径下变差」的处理；口径变更时旧基线的数值已不可比）。
   若是**代码**变好，仍一律走 `--update`。
6. **`m_max_sleep_ms`**：旧口径扫**全仓**的 `Task.sleep`，于是 `LoginView` 的 1 秒
   与 `RefreshLoop` 的 1 秒（都不在启动路径上）也被算进来 —— 指标写着「启动路径」，
   量的却是「全仓最长的 sleep」。新口径只扫启动路径上的文件
   （`CarKeeperApp.swift` + `Features/SplashView.swift`）。
7. **`zeroa11y`（`_collect_zero_a11y` 与 `m_zero_a11y_files`）**：只统计声明了
   `: View` / `: SwiftUI.View` 的文件（Batch 2 落地时执行，届时同步改 `zeroa11y`
   的自测探针为 `struct Probe: View`）。非 View 文件从基线里移除，
   **不计入「可访问性修复」的功劳**——这是口径修正，不是 UI 修复。

## 取舍

- **放弃「不改口径，让代码去追指标」**：给 9 个非 View 文件加 `.accessibilityLabel`
  确实是能让指标变好，但那是**伪修复**（修饰符挂在没有任何东西渲染的值类型上，
  VoiceOver 永远读不到），只会让门禁失去可信度。
- **放弃「直接改分数」**：所有改动都改的是**取数函数**本身，分数由函数重算出来；
  函数有 `--selftest` 的框架继续保留。
- **代价**：口径校准后 `a11y_adr` 的计数仍为 2，但含义变了：
  现在两份都是真切提到 `scaledSize` 的 ADR（ADR-0009 写了取舍、ADR-0010 写了口径）。
- **不做**：`store_network_tests` 的口径本轮不动（它的 6 个命中是真实特征测试）。

## 后果

- 记分卡数值变化可解释：每一项的变化都能追到「代码变了」或「口径变了」，
  后者全部记录在本 ADR。
- 如果有人改 job 名绕开 `tests_on_push`，新的 `citestgate` 门禁（Batch 1）
  会直接去工作流里找「push 上跑得动的测试命令」，绕不过。
- `zeroa11y` 的基线在 Batch 2 前仍是 18（含 9 个非 View），Batch 2 收窄后为 0。

## 可逆性

改动都在 `scan/scorecard.py` 的几个 `m_*` 函数里，可逐条 `git revert`；
口径变更后的基线通过 `--seed` 写入，回滚时随代码提交一起回退。

## 验证

- `python scan/scorecard.py --report`：`perf_markers=6`、`a11y_adr=2`（ADR-0009 + 本 ADR）、
  `max_sleep_ms=600`（启动路径口径；Splash 的 1.5 秒硬 sleep 已改为 0.6 秒）、
  `test_count=90`（并集去重）、`tests_on_push=0`（Batch 1 后变 1）；
  其余维度与指标无退步。
- `python scan/all.py` 45 条门禁全绿；`python scan/adrgate.py` 通过（10 份 ADR）。
- Batch 1 / Batch 2 落地时各自的验收另行记录在对应批次说明中。
