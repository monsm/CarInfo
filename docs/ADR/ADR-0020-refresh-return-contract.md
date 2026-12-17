# ADR-0020：刷新方法的返回口径按实况更正（更正 ADR-0019 决策点 2）
- 日期：2026-12-17
- 状态：已决
- 关联：`docs/ADR/ADR-0019-features-through-state.md`、`CarKeeper/CarKeeper/AppStore.swift`、`CarKeeper/CarKeeper/Models/NetworkContracts.swift`
## 背景
ADR-0019 的决策点 2 写的是「**状态层不回吐裸字典**：刷新方法返回类型化 DTO
（`CAChargeInfo` / `CAControlStatus` / `CACarLocation`），控车结果查询返回
`ControlTaskStatus`」。第二轮全维度审计（2026-12-16）逐方法核对 HEAD 后发现，
**实现与这句话并不一致**：

1. `refreshCharge` / `refreshControl` / `refreshCheck` / `refreshLocation` / `refreshPm25`
   五个方法实际返回 `Bool`：`true` 表示本次拿到了数据并已写缓存，`false` 表示
   没有车或该源没有数据。界面只拿这个 Bool 决定显示什么、记不记缺源。
2. `refreshMessages` 返回 `[MessageItem]`——解码后的**领域类型**，不是裸字典，
   也不是 CA* DTO。
3. 类型化 DTO 确实存在，但它们是状态层**内部**的产物：`saveCache` 写缓存之前，
   状态层用 `CAChargeInfo` / `CAControlStatus` / `CACarLocation` 判空、取值、
   喂给历史记录与提醒调度；DTO 从未出现在刷新方法的签名上。

也就是说，ADR-0019 把「内部用 DTO 解码」写成了「返回 DTO」。读者按字面理解，
会以为界面拿到的是 DTO，进而按 DTO 去写调用点——那是一句会误导人的假话。
## 决策
1. **以本 ADR 为准更正口径**：五个单源刷新返回 `Bool`（成功与否），
   `refreshMessages` 返回 `[MessageItem]`；类型化 DTO 只在状态层内部使用。
2. **不为了让文档对上而改签名**。把 DTO 提到返回值上，会把解码细节重新漏回
   Features——那正是 ADR-0019 要消掉的反向依赖。界面对一次刷新需要的全部信息
   就是「成没成、缺了哪一源」，`Bool` 加缺源集合已经够用。
3. **ADR-0019 正文不改**（决策记录不可变）。本 ADR 作为其决策点 2 的更正说明，
   `docs/README.md` 的索引里两条并列，读旧条目的人能顺着编号找到更正。
## 取舍
- **改口径还是改代码**：改代码能换来字面一致，但方向是倒退（界面重新耦合解码
  类型），且会牵动全部调用点与测试；改口径只改一句话和一份 ADR，方向与
  ADR-0019 一致。选后者。
- **代价**：读 ADR-0019 的人必须同时读到这一条才知道实况。索引里两条并列、
  本 ADR 标题直接写「更正 ADR-0019 决策点 2」，把这道阅读成本压到最低。
- **不做的事**：不删除、不改写 ADR-0019；不因为「文档说 DTO」而新增一层
  DTO 转发。
## 后果
- 今后核对「状态层返回什么」以本 ADR 为准：五个 Bool、一个 `[MessageItem]`。
- 若未来某个刷新方法确实需要把 DTO 交给界面（例如界面要直接展示 DTO 的派生
  字段），那是一次**新的**决策，另写一份 ADR 并给出调用点迁移与测试，不在
  本 ADR 里预授权。
- `adr_count` 记分卡项随之 +1；doc 索引多一行，无代码影响。
## 可逆性
- 纯文档变更：删除本文件、还原 `docs/README.md` 的索引行即可完全回退。
- 不涉及任何代码、测试、门禁基线。
## 验证
- `python scan/all.py`：`adrgate.py` 校验六节结构、编号连续（0019 → 0020）、
  索引可查；49 条门禁全绿。
- `python scan/scorecard.py`：八维不退步（`adr_count` 19 → 20，只涨不跌）。
- 不做真机验证：本 ADR 不改行为。