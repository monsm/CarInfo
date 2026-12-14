# docs/ —— 从哪读起

这个目录里只有三类东西：**审计**（当时发现了什么）、**计划**（打算怎么改）、
**决策记录**（最后决定了什么，以及为什么）。

## 当前的基线

| 文件 | 是什么 | 什么时候读 |
|---|---|---|
| [REFACTOR_AUDIT_2026-12-04.md](REFACTOR_AUDIT_2026-12-04.md) | **当前基线**：第二轮全维度审计（八维度记分卡 + 五个结构性问题 + 分批计划 + 待拍板决策） | 想了解「现在欠了什么」时，先读这份 |
| [REFACTOR_PLAN_2026-12-02.md](archive/REFACTOR_PLAN_2026-12-02.md) | 第一轮的分批计划（Batch 0–6）与其中的项目约定（§1.6 不写代码注释）——**已归档** | 想了解「当初打算怎么改」时 |

### 历史（已归档）

`archive/REFACTOR_AUDIT_2026-12-02.md` 是第一轮审计，已被 12-04 那份取代；
`archive/REFACTOR_PLAN_2026-12-02.md` 是第一轮的分批计划（保留作时间线记录）。

## 决策记录（ADR）

决策记录**不可变**：写错了不删，写一份新的并在旧的里加一行「被 XXX 取代」。
删掉决策记录等于让后来的人重复走一遍当初的弯路。

| ADR | 决定了什么 | 状态 |
|---|---|---|
| [ADR-0001-source-root-consolidation.md](ADR/ADR-0001-source-root-consolidation.md) | 源码根收口为一个（App target 只剩一条 source path） | 已执行（可逆） |
| [ADR-0002-ratchet-baseline-semantics.md](ADR/ADR-0002-ratchet-baseline-semantics.md) | 棘轮基线记实况不假装干净；`--update` 只收缩不扩张 | 已决 |
| [ADR-0003-new-gates-selection.md](ADR/ADR-0003-new-gates-selection.md) | 这一批新增哪六条门禁，以及为什么不做 SwiftLint 接入 | 已决 |
| [ADR-0004-ci-test-budget.md](ADR/ADR-0004-ci-test-budget.md) | CI 测试预算：纯函数测试 per-push 上 ubuntu，全量 App 测试仍每周 | 已决（待确认） |
| [ADR-0005-server-contract.md](ADR/ADR-0005-server-contract.md) | 服务端契约：token / PIN 出 URL —— 先抓包，不猜 | **待确认**（前置是一次真机抓包） |
| [ADR-0006-control-success-semantics.md](ADR/ADR-0006-control-success-semantics.md) | 控车「成功」是两态：已提交 / 已确认 | 已决（待确认） |
| [ADR-0007-data-migration-and-doc-cleanup.md](ADR/ADR-0007-data-migration-and-doc-cleanup.md) | 数据迁移一次性做、旧数据留一个版本；文档归档 + 建索引 | 已决（待确认） |
| [ADR-0008-localization.md](ADR/ADR-0008-localization.md) | 本地化：承认不做，删掉死配置 | 已决（待确认） |
| [ADR-0009-a11y-scaled-size.md](ADR/ADR-0009-a11y-scaled-size.md) | 动态字号封顶（`scaledSize` 1.3× / 1.2×）是取舍：哪些允许封顶、哪些必须重排；XXXL 走查清单 | 已决 |
| [ADR-0010-scorecard-metric-calibration.md](ADR/ADR-0010-scorecard-metric-calibration.md) | 记分卡与 a11y 判据的口径校准（四项取数修正 + zeroa11y 只计 View 文件） | 已决 |

`scan/adrgate.py` 守着这份清单：每份 ADR 的结构、编号连续性、索引完整性，
以及**审计 §7 里每一条待拍板决策都必须有对应的 ADR** ——
「还没定」与「忘了记」在输出上长得一模一样，所以要分开记。

## 门禁

门禁在仓库根的 `scan/`（Python），本地一条命令跑齐：

```
python scan/all.py
```

清单以 `.github/workflows/ios-build.yml` 为**唯一真源**（`scan/all.py` 从那里读，
不抄一份 —— 抄一份的后果是 CI 加了门禁、本地却不知道）。
