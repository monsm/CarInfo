# docs/ —— 从哪读起

这个目录里只有三类东西：**审计**（当时发现了什么）、**计划**（打算怎么改）、
**决策记录**（最后决定了什么，以及为什么）。

## 当前的基线

| 文件 | 是什么 | 什么时候读 |
|---|---|---|
| [REFACTOR_AUDIT_2026-12-04.md](REFACTOR_AUDIT_2026-12-04.md) | 最近一轮**完整**的全维度审计（八维度记分卡 + 五个结构性问题 + 分批计划 + 待拍板决策）—— **快照于 2026-12-04**，正文不改 | 想了解「那一轮欠了什么」时 |
| `python scan/scorecard.py --report` | **当前实况**：八维度记分卡与棘轮基线 | 想知道「现在到底多少分、哪一维最差」时，**先跑这个** |
| [ADR/](ADR/) | 决策记录：每一条「为什么这么定」 | 想知道「为什么是这样」时 |

> 审计文档是**快照**，不是现状。它记的是 2026-12-04 那天的事。
> 之后每一条决定都写进 [ADR/](ADR/)，每一次分数变化都由
> `scan/scorecard.py` 与 `scan/ratchet.json` 记着 —— 这两样才是现状。

### 历史（已归档）

| 文件 | 是什么 |
|---|---|
| [archive/REFACTOR_AUDIT_2026-12-02.md](archive/REFACTOR_AUDIT_2026-12-02.md) | 第一轮审计（已被 12-04 那份取代） |
| [archive/REFACTOR_PLAN_2026-12-02.md](archive/REFACTOR_PLAN_2026-12-02.md) | 第一轮的分批计划（Batch 0–6）与其中的项目约定（§1.6 不写代码注释） |
| [archive/REDESIGN-STATUS.md](archive/REDESIGN-STATUS.md) | 2026-09 的逐轮改造日志（约 355 KB）—— 想知道「为什么是这样」时 |
| [archive/REFACTOR_SUMMARY.md](archive/REFACTOR_SUMMARY.md) | 某一轮重构的交付说明（约 540 KB） |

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
| [ADR-0011-scorecard-metric-honesty.md](ADR/ADR-0011-scorecard-metric-honesty.md) | 记分卡口径诚实化（inline_cn / font_literals / color_literals / a11y_uses / store_network_tests 五项重定义）+ 规格指纹进基线：改口径必须留 ADR | 已决 |
| [ADR-0012-gate-scope-coverage.md](ADR/ADR-0012-gate-scope-coverage.md) | 门禁范围要盖住它声称要盖的代码：notypedict 纳入 `AppStore.swift`（与记分卡对齐到同一份债）、nocomments 纳入 `Packages/` | 已决 |
| [ADR-0013-decision-status-review.md](ADR/ADR-0013-decision-status-review.md) | 决策状态要能对账：已决 ≠ 已落地 ≠ 已验证；12 份 ADR 的状态矩阵 + 文档入口/归档清理 | 已决 |
| [ADR-0014-swiftlint-ci-baseline.md](ADR/ADR-0014-swiftlint-ci-baseline.md) | SwiftLint 进 CI：钉死版本 + sha256 校验、违规基线只许收缩（1713 处如实记账）、build.sh 与 CI 同一把尺子；记分卡 `swiftlint_in_ci` 口径同时收紧 | 已决 |
| [ADR-0015-a11y-depth.md](ADR/ADR-0015-a11y-depth.md) | 可访问性深度：13 个输入框有名字、27 处装饰性图标不进无障碍树、起点→终点的箭头改成「到」而不是隐藏、小时滑杆按小时步进并给数值与可调节动作 | 已决 |
| [ADR-0016-composition-root.md](ADR/ADR-0016-composition-root.md) | 组合根：依赖在 `AppEnvironment` 装配、root Group 注入、视图改用 `@Environment(AppStore.self)`；静态上下文 / AppIntents / Services 三处例外写明 | 已决 |
| [ADR-0017-flexobject-boundary.md](ADR/ADR-0017-flexobject-boundary.md) | 数据边界用 FlexObject 容错容器而不是严格 Decodable：大小写混用与数字/字符串混用照旧容忍，14 个 CA* DTO 与全部调用点同批迁移 | 已决 |
| [ADR-0018-cold-start-readiness.md](ADR/ADR-0018-cold-start-readiness.md) | 启动页退出改由真实就绪信号驱动（删掉 600ms 装饰 sleep）、三处固定高度改 minHeight、两条 hairline 改用 DSDivider | 已决 |
| [ADR-0019-features-through-state.md](ADR/ADR-0019-features-through-state.md) | Features 不再直连传输层：六个单源刷新 + 登录三步走 AppStore、返回值类型化、消息领域类型搬进 Models、Dev 自检走状态层 | 已决 |
| [ADR-0020-refresh-return-contract.md](ADR/ADR-0020-refresh-return-contract.md) | 更正 ADR-0019 决策点 2 的返回口径：五个单源刷新实际返回 Bool、消息返回 `[MessageItem]`，DTO 只在状态层内部使用 | 已决 |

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
