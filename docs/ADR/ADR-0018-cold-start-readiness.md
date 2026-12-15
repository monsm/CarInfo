# ADR-0018：启动页退出改由真实就绪信号驱动，而不是装饰 sleep

- 日期：2026-12-15
- 状态：已决
- 关联：`CarKeeper/CarKeeper/CarKeeperApp.swift`、`CarKeeper/CarKeeper/Features/SplashView.swift`、`CarKeeper/CarKeeper/Features/Login/LoginView.swift`、`CarKeeper/CarKeeper/Features/Trips/MessagesSection.swift`、`CarKeeper/CarKeeper/Design/DSContainers.swift`

## 背景

冷启动路径上有三处「为了看起来不闪」而写下来的东西，其中两处是纯装饰：

1. `CarKeeperApp.swift` 的启动页分支里 `try? await Task.sleep(nanoseconds: 600_000_000)`
   之后无条件 `showSplash = false`。这 600ms **不等待任何数据**：
   真正的 `bootstrap()` 由 root 的 `.onAppear` 在 t=0 并行发起，两者互不相干。
   于是用户为一段「什么都没有发生」等了 600ms。
2. `SplashView.swift` 自带 1.1 秒的进度条动画与 `asyncAfter` 自溶解。
   父层在 600ms 就把视图移除了 —— 所以那段溶解动画**从来没有播完过**，
   它只在源码里存在。
3. 三处文本控件用 `.frame(height:)` 写死高度（登录输入框与短信按钮 50pt、
   消息搜索栏 44pt）。这三个控件里的文字都随 Dynamic Type 放大，
   大字号下行高超过写死的高度就会被裁掉。
   另有两条内联 hairline（`Rectangle().fill(hairline).frame(height: 0.5)`）
   与设计系统里的 `DSDivider` 逐字符相同 —— 同一根线写了两遍。

## 决策

1. **启动页退出由真实就绪信号驱动**：未登录 → 立即退出；已登录且内存里没有车
   → 等 `bootstrap()` 成功**或**失败都退出；已登录且车已在内存 → 立即退出。
   `bootstrap()` 的发起从 root 的 `.onAppear` 移到启动页的 `.task`
   （**唯一发起处**，否则会发两次请求）。
2. **删掉启动页的自溶解**：视图被父层移除就是退出；进度条动画留着（它是装饰，
   不挡路）。原来的 600ms `Task.sleep` 一并删掉。
3. **三处写死高度改 `minHeight`**：默认字号下视觉与布局不变，
   大字号下容器随内容增长。
4. **两条内联 hairline 改用 `DSDivider`**：同一根线只留一份实现。
5. **地图把手的 44pt 热区改 `minHeight`**：它本来是给 5pt 胶囊扩大点击区用的下限，
   不是内容高度。

## 取舍

- **未登录时启动页几乎看不见（可能一闪而过）**：这是「不拿装饰延迟挡用户」的代价。
  另一种做法是保留一个最小展示时长 —— 那就是把那 600ms 换个名字继续留着，
  而指标与用户体验都会继续说谎。
- **bootstrap 慢的时候启动页会停留**：这是**真的在等数据**，与之前的
  「等完还是不等数据」相反。慢网下用户会看到启动页停着而不是空白页，
  这是可接受的；关键是它不再假装在加载。
- **bootstrap 移进 `.task` 后与视图同生命周期**：视图被移除则任务取消。
  我们的顺序是「先等它结束，再移除视图」，所以取消只会在异常路径发生
  （用户此时会被留在登录/引导页，而不是半加载的地图）。
- **三处 `minHeight` 的下限仍保留**：小字号下按钮还是 50pt 高（视觉不变），
  只是不再把大字号的内容裁掉。

## 后果

- 记分卡：`max_sleep_ms` 600 → 0，`fixed_heights` 16 → 10，
  性能维度 8.22 → 9.72。
- 冷启动的第一屏时间由「600ms + 数据到达时间」变成「数据到达时间」
  （未登录时是「0 + 一帧」）。
- 写死的固定高度少 6 处：3 处文本控件、2 条 hairline 换组件、1 处热区下限。

## 可逆性

- 纯代码改动，回滚即恢复 600ms 装饰延迟（但会把「等待数据」也一起退回去）。
- `minHeight` 与 `DSDivider` 都是逐字等价的替换，回滚无风险。

## 验证

- `python scan/all.py`：49 条门禁全绿。
- 记分卡：性能维度与两项指标按预期变化（`--update` 已收紧基线）。
- 编译与运行：CI 的 `build-unsigned-ipa` + `pure-tests`。
- **真机冷启动首屏（未做）**：未登录首屏、已登录慢网首屏、bootstrap 失败回退，
  这三项需要真机与网络条件，本轮没有条件做 —— 记在这里而不是假装验过。
