# ADR-0001：源码根收口为一个

- 日期：2026-12-14
- 状态：已执行（可逆）
- 关联：REFACTOR_AUDIT_2026-12-04 §3.1、§6.2 第二批；记分卡 `source_roots`

## 背景

`CarKeeper/project.yml` 里 App target 声明了**三个** source path：

```yaml
sources:
- path: CarKeeper/
- path: Design
- path: Services
```

也就是说同一套代码被切成三棵树，而「这个文件在哪」与「谁编译它」要靠两处声明对齐才能回答。

这不是审美问题，是三个具体的故障面：

1. **改错了地方不会报错。** `CarKeeper/Services/` 与 `CarKeeper/CarKeeper/Services/` 同名并存，两边都被声明为 source，于是两份都能编译；改了一份、以为生效了，另一份照旧参与编译 —— 没有编译错误、没有测试失败，只有行为不对。
2. **门禁要维护两份路径。** `scan/_roots.py` 记了 4 个根，`scan/paths.py` 展开 source path，`scan/scan.py`、`scan/targets.py` 各有一份自己的根列表。三处一旦漂移，漂掉的那棵树**照样编译通过**（都被声明了），漂掉的只是「这一份到底算不算数」。
3. **「文件在哪」的答案不唯一。** 新人问「保值的算法在哪」，答案可能是两个路径。

审计 §3.1 的原话：这是最便宜的一刀，却没人砍。原因是它需要一次性改二十几个门禁配置文件，而每一处改动都要重新验证「编译参与的文件集合没变」—— 而这件事在没有编译器的机器上没法直接验。

## 决策

把 `CarKeeper/Design/` 与 `CarKeeper/Services/` 全部 `git mv` 进 `CarKeeper/CarKeeper/` 下的同名层目录（`CarKeeper/CarKeeper/Design/`、`CarKeeper/CarKeeper/Services/`），App target 只留**一条** source path：

```yaml
sources:
- path: CarKeeper/
```

同步改动的地方（必须同时改，否则门禁与事实脱节）：

| 文件 | 改什么 |
|---|---|
| `CarKeeper/project.yml` | 三条 source path → 一条 |
| `scan/_roots.py` | `EXISTING_ROOTS` 去掉两个顶层目录 |
| `scan/scan.py` | `APP = ["CarKeeper", "Design", "Services"]` → `["CarKeeper"]` |
| `scan/targets.py` | `TARGETS` 同上 |
| `scan/lintcfg.py` | `SWIFT_EXTRA_ROOTS` 去掉 Design/Services |
| `scan/{copy,printguard,expand,glass,spacing}.py` | 扫描目录合并进 `APP` |
| `scan/{orphans,delguard,extguard,paidcap,initguard,oneentry}.py` | 作用域目录去掉顶层两个 |
| `scan/localstore.py` | `SERVICES` 指向新位置；`TOP_DIRS` 去掉重复扫描 |
| `scan/expand.py` | 例外表里那条 `Services/BillingAndCalendar.swift:8` 的键改成相对 `APP` 的新路径 |
| `scan/ratchet.json` | 两条基线键跟着改名（**同一条债换了个路径，不是新增**） |
| `scan/paths.py` / `scan/perf.py` / `scan/glass.py` | 描述现状的正文同步（历史事故记录不动） |

## 为什么这一刀是编译中性的

搬之前 `Design/` 与 `Services/` 都**被声明为 source**，搬之后它们的内容仍然落在 `CarKeeper/` 这一个被声明的路径里。所以：

- 参与编译的文件集合完全没变（123 个 Swift 文件 → 123 个）；
- 类型定义一个不多一个不少（`scan/targets.py` 与 `scan/scan.py` 会复核这一点）；
- 验证方式不是「看着像对」，而是**逐 blob 比对**：HEAD 与工作区在 App target 下的 blob 集合完全相同（145 个唯一 blob），`git status` 把 16 个文件全部识别为 `R`（rename）而不是 `D` + `??`。

## 取舍

- **放弃**：顶层 `Design/` 与 `Services/` 这种「按类型横切」的目录布局。它其实是一种可读的约定 —— 一眼看到 `Services/` 就知道那层是服务。但它与「App target 只有一个源码根」不能共存，而后者更值钱：它让「改这份会不会生效」从一个需要推理的问题变成一个不需要推理的事实。
- **保留**：目录名本身。`CarKeeper/CarKeeper/Services/` 里的分层没变，`scan/paths.py` 的覆盖检查仍在工作 —— 现在它从「防漏」变成了「防回退」：谁再往 spec 里加第二个 source path，或加一个不在任何 source path 之下的目录，当场就会被报出来。
- **代价**：这一刀要改二十几个门禁配置文件，全部改完才敢提交。中间态是「门禁与事实脱节」，所以必须一次改完再跑全套，而不是分批。

## 后果

- 记分卡 `source_roots` 3 → 1，**架构分层** 4.67 → 5.67（+1.00），总分 41.10 → 44.82。
- 「这个文件在哪」从此只有一个答案。
- 后续的 Feature 拆分（审计 Batch 5）、DTO 边界（Batch 3）、组合根（Batch 4）都在这个布局上做，不必再考虑「搬文件时三棵树怎么办」。

## 可逆性

可逆，且可逆成本极低：`git revert` 一次提交即可恢复三个 source path（门禁配置一起回滚）。没有改动任何一行 Swift 逻辑，revert 之后编译参与的文件集合同样不变。

## 验证

- 本地 39 条门禁全绿（含 `scan/targets.py`、`scan/scan.py`、`scan/paths.py`、`scan/orphans.py` 这四条直接盯着布局的）。
- 编译中性由 blob 集合逐个比对证明（见上）。
- 真正的编译验证仍然只有 CI 能给 —— 这台机器上没有 Swift 工具链。
