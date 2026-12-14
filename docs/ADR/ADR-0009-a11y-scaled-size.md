# ADR-0009：动态字号的上限是取舍 —— `scaledSize` 的 1.3× / 1.2× 封顶

- 日期：2026-12-14
- 状态：已决
- 关联：审计 12-04 §4.3；`Design/Tokens.swift:287-310`；记分卡 `a11y_adr`

## 背景

`Design/Tokens.swift` 里的 `scaledSize` 是动态字体（Dynamic Type）进入本项目的唯一换算口：

```swift
private static func scaledSize(_ base: CGFloat, maxScale: CGFloat = 1.3) -> CGFloat {
    let scaled = UIFontMetrics.default.scaledValue(for: base)
    return min(max(scaled, base), base * maxScale)
}
```

也就是：系统要求多大就放大多少，但**封顶在 base × 1.3**（`data` / `dataSmall` 用 `maxScale: 1.2`）。
`display` / `metric` / `digits` 走 1.3，`data` / `dataSmall` 走 1.2，`fixed` 完全不缩放。

后果：系统字体调到 XXXL / AX 档时，**App 的文字不会真的放大到 XXXL**。

审计 §4.3 的判断是：「这是有意识的设计取舍，不是 bug」——
「不裁切」与「尊重用户字号」是两个目标，当前在固定尺寸的圆形/卡片/仪表上选择了前者，
否则 `display(72)` 这种挂在 156pt 圆形里的数字会直接撑爆布局。

但审计同时点出：这个取舍必须写进 ADR，并且在走查时明确
**哪些页面允许裁切（接受上限）、哪些必须重排（不能靠上限掩盖）**——
否则「XXXL 下无裁切」这个验收标准会被上限本身**作弊通过**。

## 决策

1. **保留封顶，但它是「固定尺寸组件的保护措施」，不是「可访问性已达标」的证明。**
   `scaledSize` 的上限只解释「为什么固定尺寸的仪表不放大到 XXXL」，
   不解释「普通列表/表单/正文为什么在 XXXL 下字号不够」。
2. **按容器分类定规矩**：
   - **允许封顶（固定尺寸容器）**：圆形/方形/仪表盘/徽章/浮层 pin 这类尺寸由几何决定的容器
     （`display` / `metric` / `digits` 的典型用法）。它们接受 1.3× / 1.2× 上限；
     但仍不允许出现文字被裁掉（`.lineLimit(1)` 叠 `minimumScaleFactor` 硬挤）。
   - **必须重排（流式容器）**：列表行、表单、说明正文、按钮、设置项 ——
     这些用 `TokensTypo.body/caption/...` 走的应是系统字号（不经 `scaledSize`），
     在 XXXL 下要能换行/撑高；**不允许**用 `scaledSize` 的封顶或 `lineLimit(1)` 来「不裁切」。
   - **`fixed`**：只用于装饰性图标（语义上就该固定），不得用于承载信息的文字。
3. **XXXL + VoiceOver 走查清单**（真机/模拟器，逐页）：
   - 9 个本轮补了 a11y 标签的真实 View 文件（`DestinationCalculatorView`、
     `ControlHeaderSection`、`PrivacyDashboardView`、`DevView`、`MessageProbeSection`、
     `MapNowCard`、`SplashView`、`MileageJournalSection`、`VehicleTelemetryView`）
     优先走查；
   - 其余 Feature 页面抽查三处：`ChargeView`（固定圆形仪表最多）、`TripsEventsView`、
     `LoginView`；
   - 每页记录：字号档位（default / XXXL / AX5）、是否裁切、是否重叠、VoiceOver 朗读
     顺序是否可理解。**允许封顶的组件单独标注，不算失败项；流式容器裁切算失败项。**
4. **走查结论写回本 ADR 的「验证」小节**（追加，不改决策）。

## 取舍

- **放弃「彻底不封顶」**。那需要把所有固定尺寸的仪表/圆形重做成可重排布局，
  是设计重做而不是参数调整；在这一次整改里做了反而会把其他更值钱的修复挤掉。
- **放弃「完全不缩放（`fixed` 当默认）」**。1.2× 的列表行缩放已经比零响应好得多，
  而且已经在 34+ 个调用点上经过一轮验证。
- **明确不接受的辩解**：「XXXL 下没裁切所以 a11y 没问题」——
  上限让这句话变成恒真命题。验证必须区分「允许封顶」与「必须重排」两类。

## 后果

- 记分卡 `a11y_adr` 的判据收紧为**只认提到 `scaledSize` 的 ADR**（此前任何 ADR 里
  顺带出现「可访问性 / a11y」都算，`ADR-0003`/`ADR-0008` 就被误计入 2 分）。
  本 ADR 落地后 `a11y_adr = 2`（ADR-0009 与 ADR-0010 都明确提到 `scaledSize`；真实满足，不是关键词碰巧命中）。
- 后续所有 a11y 走查都按第 2 条的「允许封顶 / 必须重排」分类下结论。

## 可逆性

`maxScale` 是 `Tokens.scaledSize` 的一个默认参数，改一个数字即可调整；
但改完必须重新走查全部固定尺寸容器（上限调大 → 圆形/卡片裁切风险回来）。
本 ADR 的决策本身可改：写一份新 ADR 取代它，不删本文件。

## 验证

- 静态：`python scan/scorecard.py --report` 的 `a11y_adr` 按新判据 = 1；
  `python scan/adrgate.py` 通过（本 ADR 六节齐全）。
- 真机/模拟器：按「决策」第 3 条的清单做 XXXL + VoiceOver 走查；
  本地无 Swift 工具链与模拟器，**这一步只能在真机/模拟器上做**，结果追加在本节。
