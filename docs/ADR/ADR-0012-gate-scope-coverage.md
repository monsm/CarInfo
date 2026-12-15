# ADR-0012：门禁范围要盖住它声称要盖的代码 —— notypedict 与 nocomments 扩容

- 日期：2026-12-15
- 状态：已决
- 关联：`scan/_ratchet.py`、`scan/notypedict.py`、`scan/nocomments.py`、
  `scan/ratchet.json`、`scan/scorecard.py`；ADR-0002（棘轮语义）、ADR-0011（记分卡口径）

## 背景

全维度审计在「门禁本身可不可信」这一层找到两处**范围与声称不符**的地方。
它们的共同形状是：**门禁声称在守一段代码，但它实际没在看那段代码** ——
于是那段代码是「无人看管」的，而看门的人以为它在看着。

### 1. `notypedict` 漏掉 `AppStore.swift` —— 同一份债，两套数字

`notypedict` 的范围是 Features / Stores / Models / Services 四个目录，
**不含 State 层的门面 `CarKeeper/CarKeeper/AppStore.swift`**。
而记分卡的 `typedict_total` 扫的是「App 四层业务代码」，
**它把 `AppStore.swift` 算进去了**。于是同一份债有两个数字：

| 口径 | 数字 |
|---|---|
| 记分卡 `typedict_total` | **179** |
| 门禁 `notypedict` 基线合计 | **164** |

差 15 处，全在 `AppStore.swift`。这不是记账误差，是**规则漏洞**：
`AppStore.swift` 是 State 层里最容易被写下 `[String: Any]` 的地方
（它负责把各 Store 的状态合并成一份给界面看），
而它恰恰是这条门禁**唯一没盖住的入口**。审计把它列为「同一份债两套数」。

实测 `AppStore.swift` 里的 15 处（`strip_noise` 抹掉注释与字符串后的代码口径）：
第 65、69、235、242、273、288、326–331、340、349、370 行 ——
`var user: [String: Any]?`、`var caches: [String: Any?]`、
`saveCache(_ patch: [String: Any?], ...)` 等。
其中第 37 行也有一处 `[String: Any?`，但它在注释里，**不计入**。

### 2. `nocomments` 漏掉 `Packages/` —— 新代码不该从第一天就欠债

`nocomments` 的范围是 `CarKeeper/CarKeeper/` 与 `CarKeeper/Tests/`，
**不含 Swift Package**。而 `Packages/CarKeeperCore/` 是 2026-12 这一轮新建的代码。
项目约定（`docs/archive/REFACTOR_PLAN_2026-12-02.md` §1.6）是「不写代码注释」，
而约定对新代码最该生效 —— 新代码从第一天起就带注释债，
等于把「历史债」这个说法变成常态。

实测 `Packages/CarKeeperCore/Tests/CorePureTests.swift`：**0 条解释性注释**。
所以纳入范围**不需要迁移基线**，只是把「新代码也在看管下」这件事变成真的。

## 决策

1. **`notypedict` 的范围加入 `CarKeeper/CarKeeper/AppStore.swift`**，
   并按 ADR-0002 的规矩做**一次性基线迁移**（`--seed`），
   把这 15 处如实记进 `scan/ratchet.json` 的 `rules.notypedict`。
   迁移后：
   - 门禁基线合计 164 → **179**，与记分卡 `typedict_total` **完全一致**；
   - 两套数字从此是同一套 —— 记分卡记多少，门禁就守多少。
   `--seed` 之后仍然是「只减不增」：新增一处照样红。
2. **`nocomments` 的范围加入 `Packages/`**（同时把 `_ratchet.SCAN_ROOTS` 加上
   `Packages`，因为 `_collect_comments` 走的是 `SCAN_ROOTS` 而不是 `swift_files()`）。
   实测 0 条注释，**不需要迁移基线**。
3. **两处都不改阈值、不改方向、不改权重** —— 这不是记分卡口径变更，
   因此**不需要 ADR-0011 的规格指纹迁移**，也不涉及 `spec` 段。
   记分卡的数值**一个都没变**（`typedict_total` 本来就是 179）。

## 取舍

- **放弃「顺手把 `AppStore.swift` 的 15 处字典也改掉」**：
  那是 B6（类型化数据边界）的活，而且它要动的是**协议形状**（缓存的 patch 字典、
  `saveCache` 的入参），不是机械替换能解决的。
  本 ADR 只做「让门禁看得到它」，不做「把债还掉」——
  两件事混在一起会让 diff 大到看不出真正改了什么。
- **放弃「把 `notypedict` 的范围扩到整个 `CarKeeper/CarKeeper/`」**：
  `Design/` 天然没有（那里不装数据），`App/` 入口层也没有。
  扩到「整个 App 目录」只会让基线里多出一堆没有意义的条目，
  而**基线越长越没人看** —— 那正是这个仓库自己的教训
  （ADR-0002 的开头就是「一轮轮审计点名的五个结构性问题，五个全在」）。
- **代价**：`notypedict` 基线从 31 条变成 32 条，合计 164 → 179。
  这是**如实记账**，不是放宽 —— 棘轮的方向没变，只是起点挪到了真实的位置。

## 后果

- 在 `AppStore.swift` 里新增一个 `[String: Any]` → **门禁红**（此前是绿的）。
- 在 `Packages/` 里写一条解释性注释 → **门禁红**（此前是绿的）。
- 记分卡与 `notypedict` 门禁对「App 里一共有多少处字典」给出**同一个数**。
  在此之前，记分卡说 179、门禁说 164 —— 差的那 15 处是无人看管的盲区。

## 可逆性

- 两条都是 `scan/_ratchet.py` 里的 scope 列表改动，可逐条 `git revert`。
- `notypedict` 的基线迁移在 `scan/ratchet.json` 的 `rules.notypedict` 里，
  回滚时连同那一行 `CarKeeper/CarKeeper/AppStore.swift|[String: Any]`: 15 一起删掉。
- 不涉及记分卡的 `spec` 段，不涉及任何指标定义，回滚零副作用。

## 验证

- `python scan/notypedict.py`：✅ 无新增，且基线与实际一致（32 条 / 179 处）。
- `python scan/nocomments.py`：✅ 无新增，且基线与实际一致（94 条）。
- `python scan/notypedict.py --selftest`：✅ 注入探针已报出。
- `python scan/nocomments.py --selftest`：✅ 注入探针已报出。
- 一致性核对：记分卡 `typedict_total` = 179，门禁基线合计 = 179（**同一份债，一个数**）。
- `python scan/all.py` 全绿。
