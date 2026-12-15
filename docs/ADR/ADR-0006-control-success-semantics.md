# ADR-0006：控车「成功」是两态 —— 已提交 / 已确认

- 日期：2026-12-14
- 状态：已决（默认选择，待用户确认）
- 关联：审计 12-04 §3.5、§7 决策 6.5；`Features/Control/CommandCenter.swift`、`Stores/ControlStore.swift`

## 背景

审计 §3.5 的判断：**三条控车路径的语义分歧比路径数量更严重**。

2026-12-14 实测（注意：审计原文的部分描述已经过时，见下文「已被修掉的」）：

| 路径 | 入口 | 是否轮询车端确认 | 写入历史的 confirmed |
|---|---|---|---|
| A | `Features/Control/CommandCenter.swift` | 是（轮询 `getControlInfo` 的 HandleStatus / CmdFinishTime） | `confirmed: outcome != nil` |
| B | `Stores/ControlStore.swift` 的 `sendControlCommand` | 否 | `confirmed: false`（Round 5 已改） |
| C | `Features/SiriShortcuts.swift` 直接调 `APIClient.shared.sendControlCommand` | 否 | 写历史，但当时缺省 `confirmed: true`（2026-12-14 已改为显式 `confirmed: false`，与 B 一致） |

**审计 §3.5 说「路径 B/C 没有 `confirmed: false`」这一句已经过时** ——
B 在 Round 5 仲裁里已经改成 `confirmed: false`（那段注释把理由写得很清楚：
「这里只确认了 HTTP 请求没有抛错，并没有确认车端真实执行结果」）。
现在真正剩下的问题是：

1. **C 绕过了整个历史通道** —— Siri 发的指令不进 `commandHistory`，
   于是「执行记录」的卡片与成功率统计里**看不到 Siri 发的指令**。
   这是**统计口径**问题，不是显示问题：用户看到的成功率不是全部指令的成功率。
2. **两态在 UI 上没有统一呈现**。`ControlHistorySection` 已经有三态
   （ok / fail / unknown，「未确认」），但「刚发出去、还没确认」这一段的
   反馈是各页面自己写的。

## 决策

1. **成功的定义是两态，不是布尔**：
   - **已提交** = 服务端受理了请求（HTTP 没抛错）；
   - **已确认** = 车端回报了真实执行结果（`getControlInfo` 的
     `HandleStatus` / `CmdFinishTime` 到位）。
   布尔 `Bool` 表达不了这两者 —— 这正是当初 `confirmed: false` 那次仲裁的背景。
2. **统一到一条路径**：`CommandService`（新增，位置待实施时定）
   是**唯一**发控车指令的地方。A/B/C 三条路径都改成调它。
   - A 保留「轮询确认」的能力（B/C 也应当具备 —— 否则它们的指令永远停在「已提交」）。
   - C 改成调 CommandService，从而**进历史**。
3. **历史里的语义固定为三态**：`success && confirmed`（确认成功）、
   `!success && confirmed`（确认失败）、`!confirmed`（未确认）。
   现有 `ControlHistorySection` 已经是这个口径，保持不变。
4. **UI 统一**：三态用三种呈现，不允许某一处把「未确认」画成「失败」
   也不允许画成「成功」。未确认的中性态是**中性**（既不是成功也不是失败），
   这一点 `Design/Tokens.swift` 里已经留好了位置
   （「`cls: \"bad\"` 是留给确认的负面结果」）。

## 取舍

- **放弃「三条路径各写各的」**。代价是 CommandService 要同时满足三处的输入形态
  （UI 的按钮、Siri 的字符串参数、历史记录的需求），
  这会让它比现在的 `APIClient.sendControlCommand` 胖一点。
  但胖在一个**有边界的地方**，比胖在三个地方好。
- **放弃「布尔 + 一个可选的确认标志」**。两态用两个独立字段表达（`success` 与
  `confirmed`），而不是 `success: Bool?` —— 后者会把「失败」与「没确认」挤进
  一个 `nil` 里，而这两件事要走的 UI 完全不同。
- **代价**：这是 Swift 改动，本地没有编译器，只能靠 CI 逐批验；
  且它牵动控车 —— 真机验证不可省。
- **不做**：「让 Siri 轮询确认」。Siri 快捷指令要在几秒内返回，
  轮询车端确认会让它经常以「已提交」结束。
  那是**正确**的结果，不是缺陷 —— 用户下次看「执行记录」时能确认。

## 后果

- 控车路径 3 → 1（记分卡 `command_paths`）。
- 「执行记录」与成功率统计覆盖全部指令，不再漏掉 Siri 那条。
- 审计 §3.5 的一部分描述作废（它描述的是 Round 5 之前的状态）——
  这件事本身说明**审计要按期复核**，否则它会变成过期的事实来源。

## 可逆性

可逆：新 Service 是新增文件，旧路径逐条迁移，迁移完再删旧路径。
每条路径的迁移是一次独立提交，随时可以停在中间状态。

## 验证

- 记分卡 `command_paths`（3 → 1）与 `command_callsites`。
- 真机：三条入口各发一次指令，比对历史记录与成功率统计。
- 本地只能验静态门禁；**控车行为必须真机验**。
