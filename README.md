# CarInfo —— 长安车管家

iOS 端的车辆状态 App：地图首页、控车、充电、保养、健康与行程。
SwiftUI + iOS 26.0，工程用 XcodeGen 生成 Xcode 工程。

## 从哪读起

| 你想知道 | 去哪 |
|---|---|
| 现在欠了什么、打算怎么改 | [docs/README.md](docs/README.md) |
| 某个决定当初为什么这么定 | [docs/ADR/](docs/ADR/) |
| 最近一轮全维度审计 | [docs/REFACTOR_AUDIT_2026-12-04.md](docs/REFACTOR_AUDIT_2026-12-04.md) |
| 接手这个项目的完整地图 | [CarKeeper/HANDOFF.md](CarKeeper/HANDOFF.md) |

**先读 `docs/README.md`。** 这个仓库的规矩（决策记录不可变、门禁只许收紧、
代码零注释）都写在那里。

## 门禁

本地一条命令跑齐 48 条静态门禁：

```
python scan/all.py
```

清单以 `.github/workflows/ios-build.yml` 为**唯一真源** —— `scan/all.py` 从那里读，
不抄一份。抄一份的后果是「CI 加了门禁、本地却不知道」。

门禁里有几条是**自测门禁**（`--selftest`）：它们会真的把仓库弄脏一次，
看自己会不会报红。一条从未被观察到变红的门禁，与一条永远绿的门禁，
在输出上长得一模一样。

## 测试

```
swift test --package-path .        # 纯函数测试（Foundation only，ubuntu 上也能跑）
```

App 层的测试（`CarKeeper/Tests/`）需要 Xcode 与模拟器，只在 CI 的每周一轮里跑。

## 构建

```
cd CarKeeper && xcodegen generate && open CarKeeper.xcodeproj
```

CI 在每次 push 上跑四轮：`static-gate`（ubuntu）、`pure-tests`（ubuntu）、
`build-unsigned-ipa`（macOS），以及每周一的 `unit-tests`（macOS，跑真实 App 测试）。

## 约定

- **决策记录不可变**：写错了不删，写一份新的并在旧的里加一行「被 XXX 取代」。
- **棘轮只许收紧**：债务记在基线里，只许变少。
- **代码零注释**：设计决策写 `docs/ADR/`，代码靠命名与类型自解释。
