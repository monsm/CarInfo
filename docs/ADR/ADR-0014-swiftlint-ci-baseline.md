# ADR-0014：SwiftLint 进 CI —— 先落基线与硬墙，尺子同时收紧

- 日期：2026-12-15
- 状态：已决
- 关联：`CarKeeper/.swiftlint.yml`、`scan/swiftlintgate.py`、`scan/scorecard.py`、`.github/workflows/ios-build.yml`、`CarKeeper/build.sh`

## 背景

SwiftLint 在这个仓库里存在了很久，却**从来没有真正跑过**：

- 记分卡的 `swiftlint_in_ci` 一直是 0 —— 它量的正是「工作流里真的跑 swiftlint 吗」；
- `CarKeeper/build.sh` 的第一步是「没装就静默通过、装了就硬墙」：本地开发机大多没装，
  于是这一步长期空转；而装了的人（比如 CI 之外的手工构建）会被历史违规挡住整个构建；
- `.swiftlint.yml` 里有**三条失效的规则标识符**：
  `collects_testcase` 与 `join_absolute_paths` 在 SwiftLint 0.65.1 的规则表里根本不存在
  （对照 `Source/SwiftLintBuiltInRules/Models/BuiltInRules.swift` 的 254 条规则逐条核过），
  `indentation_size` 的真实标识符是 `indentation_width`，而且它是 **OptInRule** ——
  光改名字不够，还得列进 `opt_in_rules`，否则它跟没配一样；
- 于是「这个项目欠多少 lint 违规」这件事**没人知道**，因为没人跑过。

审计给「接 SwiftLint」这一条写的验收口径是：**先把结果存成基线**（只增不减的棘轮），
**不要求当场全绿**。理由与 ADR-0002 一致：一条新门禁上线当天就红，只能靠放宽基线过关，
而放宽基线正是本仓库反复出现的那种「改尺子涨分」。

## 决策

1. **基线 + 门禁骨架。** 新增 `scan/swiftlintgate.py`，把违规按
   `仓库相对路径|规则名` 计数，存进 `scan/swiftlint_baseline.json`。
   门禁的语义与其它棘轮门禁一致：新增 → 红，减少 → 红（提示 `--update` 收缩）。
2. **基线记版本与配置指纹。** 基线同时记 `swiftlint_version` 与
   `.swiftlint.yml` 的 sha256：版本对不上 → 红（不同版本的规则集不同，计数不可比）；
   配置变了 → 提醒重新生成基线。**尺子变了必须留痕**，不许悄悄换尺子。
3. **CI 装钉死版本。** SwiftLint 0.65.1 的官方 Linux 二进制，sha256 校验通过才安装
   （`caeed6f4…59d`），版本与校验和都写在工作流的 `env:` 里。装的是 `swiftlint-static`：
   官方那个 `swiftlint` 的 ELF 依赖 `libcurl.so.4` / `libxml2.so.2`，
   而 ubuntu runner 上没有 libxml2（第一次装就撞上
   「error while loading shared libraries: libxml2.so.2」）；静态版的 DT_NEEDED 是空的。
4. **门禁进 static-gate 的清单，不许 `continue-on-error`。**
5. **「没跑」必须能被看出来。** CI 里找不到 swiftlint 二进制 → **红**
   （硬墙装不上 = 门禁形同虚设）；本地没有 → 跳过，但必须打印「这一步**没有跑**」。
   「没跑」与「跑了没问题」在输出上长得一模一样 —— 这是本仓库最熟的那类坑。
6. **build.sh 改用同一把尺子。** 它现在直接调 `swiftlint lint --strict`，
   于是历史欠债会把整个构建挡住。改成调 `scan/swiftlintgate.py`：
   没装就大声说明（不再静默），装了就按基线比 —— 新增违规仍然挡住构建，
   历史欠债不再挡住。
7. **记分卡口径同时收紧。** `swiftlint_in_ci` 从「工作流里出现过 `swiftlint lint` 这几个字」
   改成「CI 里装了钉死版本并跑门禁，且**违规基线为空**」。
   这是收紧不是放水：分数更难拿，所以这一轮它仍然是 0；
   口径变更本身分数中性（ADR-0011 的规矩：不许靠改口径涨分）。

## 取舍

- **为什么不先修完违规再上线门禁**：修完再上线意味着「上线那一刻一定是绿的」，
  但没人知道要修多少 —— 真到上线时才发现欠 1713 处，这一轮就废了。
  落基线的代价是多一份要维护的账本，收益是「欠多少」从猜测变成一个事实。
- **为什么基线不放在 `scan/ratchet.json`**：那个文件被三个写者共用
  （`_ratchet` / `scorecard` / 各条棘轮门禁），多一个写者就多一次互相覆盖的风险。
  独立的 `scan/swiftlint_baseline.json` 还能多记两样东西 —— swiftlint 版本与配置指纹；
  那两样是「基线可比性」的保证，塞进通用账本反而格格不入。
- **为什么口径收紧而不是保持原样**：原判据是文本匹配，一句注释就能满足它。
  收紧后的判据要求三件事同时成立（钉死版本 + 门禁在清单里 + 违规清零），
  对应的是「硬墙真的立住了」，而不是「工作流里出现过那七个字」。
- **为什么 `Packages/` 也在 lint 范围内**：Package 里的源码也是产品代码，
  测试代码也是代码；lint 的范围跟着源码树走，不跟着 target 走。
- **为什么不排除任何文件**（沿用 `.swiftlint.yml` 里已有的理由）：
  把文件写进 `excluded` 会让它**整份文件**退出 lint ——
  连 `force_unwrapping`、`implicitly_unwrapped_optional`、`legacy_hashing`
  这些真正防事故的规则一起退出，被排除的恰好是最大、最复杂的那些文件。

## 后果

- **现在欠多少，是有数的**：基线记 **1713 处违规 / 430 个键**，横跨 31 条规则。
  最多的几条：`identifier_name` 98、`conditional_returns_on_newline` 89、
  `implicit_optional_initialization` 40、`sorted_imports` 38、`closure_body_length` 30、
  `vertical_parameter_alignment_on_call` 21、`leading_whitespace` 17、
  `force_unwrapping` 14、`vertical_whitespace` 13、`large_tuple` 11。
- **基线里有一批「以前根本没被检查过」的违规**：`opt_in_rules` 里那 40 多条规则
  从来没跑过，修好配置标识符之后它们才第一次生效。
  所以基线里的 1713 处不是「新欠的债」，是「一直存在但从没人量的债」。
- **static-gate 会多花一分多钟**（下载 64 MB 二进制 + 跑一遍 131 个 Swift 文件），
  ubuntu 是 1 倍计费，可以接受；它也是 `build-unsigned-ipa` 的前置，
  所以它红 = 后面那轮 10 倍计费的 macOS 也省下来。
- **多了一份要维护的账本**：每修掉一批违规就要跑一次 `--update` 收缩基线，
  否则 CI 报「基线过期」—— 与其它棘轮门禁同一套语义。
- **本地开发机没装 swiftlint 时这一步不跑**；build.sh 会明说，CI 仍然硬墙。
- **记分卡 `swiftlint_in_ci` 这一轮仍是 0**，下一批把违规清零后它才翻成 1。
- **下一批要做的判断不止「修代码」**：这 1713 处里，哪些规则真的防事故
  （`force_unwrapping` / `implicit_optional_initialization` / `large_tuple` / `cyclomatic_complexity`），
  哪些只是口味且与本项目实际写法冲突（`conditional_returns_on_newline` / `identifier_name`）。
  前者改代码，后者要写一份 ADR 说明为什么不适用 —— **不许靠悄悄删规则来让基线变小**。

## 可逆性

- 门禁脚本、基线文件、工作流改动都可逆：删掉 `scan/swiftlintgate.py`、
  从清单里去掉、删掉 `scan/swiftlint_baseline.json` 即可回到今天的状态。
- `.swiftlint.yml` 的三处修正与 `build.sh` 的改动随时可改。
- 记分卡口径的变更**不可静默回退**：要改回去必须再写一份 ADR
  （ADR 不可变原则），`scan/ratchet.json` 的 `spec` 段会记下指纹，
  改回去同样要留迁移记录。

## 验证

- `python scan/swiftlintgate.py --selftest`：假 lint 输出的计数 / 比较 / 收缩 / 汇总
  都按预期报出（新增报红、减少提示收缩、新键不进基线）。
- `python scan/all.py`：本地清单全绿（本地没有 swiftlint 二进制，
  门禁跳过并打印「这一步没有跑」；CI 里它是硬墙）。
- CI（static-gate）：装 SwiftLint 0.65.1（sha256 校验）→ 跑门禁 →
  与基线一致才绿；少一条或多一条都红。
- 基线由**跑 lint 的那台机器**生成：seed 分支上的一次性步骤产出 artifact，
  回填进仓库后删掉那个步骤 —— main 上永远不自动生成基线，
  基线只能靠显式的一次性动作产生，且 diff 在 commit 里看得见。
- `python scan/scorecard.py --selftest`：规格指纹一致（改口径留了 ADR），
  篡改指纹被抓。
