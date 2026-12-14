#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
nosingleton.py —— Features / Stores 里不许再长出全局单例

为什么需要它（这是审计里最贵的那条结论）：

  2026-12-04 的审计把「29 个 `static let shared`」列成五个结构性问题之一，
  并且写明了一件容易被跳过的事：**病根不是「单例多」，是「没有组合根」。**
  没有一处地方负责把依赖装配起来（没有 `AppEnvironment` 这样的根），
  于是每个类型都得自己去够那个全局实例 —— 而一旦它可以自己去够，
  它就既没法被替换（离线态、预览态、测试替身都进不来），
  也没法被单独测（谁也说不清它到底依赖了谁）。

  与其一次性把 29 个单例全拆掉（那是几周的活，且每一步都只能靠 CI 编译来验），
  先做**棘轮**：现存的那几个记进基线，此后 Features / Stores 里**不许再出现新的**。
  这是「先止血，再放血」—— 顺序反过来的话，新写的代码会继续按老的形状写，
  等三个月后再拆，拆的就不是 29 个而是 60 个。

判据：
  · 范围：`CarKeeper/CarKeeper/Features/` 与 `CarKeeper/CarKeeper/Stores/`。
    更外层（`AppStore` 本身、`APIClient` 这些基础设施）的单例**不在本条范围内** ——
    组合根本来就要有一个全局入口，把那条也禁掉等于把「有组合根」这件事也禁掉。
  · 命中：`static let shared` / `static var shared`（只认这一种写法，
    不猜「也许作者想叫别的名字」的静态实例 —— 猜中的判据会被误报淹没）。
  · 基线：`scan/ratchet.json` 的 `rules.nosingleton`，格式「相对路径|命中标签 → 次数」。
    **只减不增**：`--update` 只收缩，新增的违规不会因为跑了一次 `--update` 就消失。

  注释与字符串在匹配前被抹掉（见 `_ratchet.strip_noise`）——
  判据只看代码，不看文案。

退出码：0 = 通过；1 = 有新增命中，或基线已过期（需要收缩）。

用法：
    python scan/nosingleton.py              # 门禁本体
    python scan/nosingleton.py --update     # 收缩基线（只缩不扩）
    python scan/nosingleton.py --selftest   # 反向自测：注入违规必须能报出来
"""

import sys

from _ratchet import run_rule, seed_rule, selftest

RULE = "nosingleton"

if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest(RULE))
    if "--seed" in sys.argv:
        sys.exit(seed_rule(RULE))
    sys.exit(run_rule(RULE, "--update" in sys.argv))
