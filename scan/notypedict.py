#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
notypedict.py —— 业务层不许用 [String: Any] 承载数据

为什么需要它（审计里唯一一条「恶化项」）：

  2026-12-02 的审计记了 173 处 `[String: Any]`，2026-12-04 记了 177 处 ——
  **24 个提交里涨了 4 处**，而同期审计文档已经把该怎么改写清楚了。
  这不是「不知道」，是「没有东西拦」：全仓 34 条门禁里没有一条管这件事，
  于是新写的契约与网络逻辑继续用字典承载，一处一处往上叠。

  `[String: Any]` 的问题不是「不好看」，是**把编译期能查出来的问题推到运行期**：
  键拼错、类型变了、字段改名，编译器一个字都不说，只在某个用户走到那一条分支时崩。
  而「某个用户走到那一条分支」通常意味着：某台车、某个月、某次充电、某个城市。

  字典只允许出现在两个地方：
    · Data 层的解码容器（那是协议的形状，不是 App 的形状）；
    · 调试页的原始转储（`RawDataSection` / `DevView`，那里就是要看原始报文）。
  这两处之外每多一处，边界就薄一分。

判据：
  · 范围：Features / Stores / Models / Services —— App 的四层业务代码。
    `Design/` 天然没有（那里不装数据），实测 0 处，纳入范围也不改变结果。
  · 命中：`[String: Any]` 与 `[String: Any?]`（可空值同样没有类型保障）。
  · 基线在 `scan/ratchet.json` 的 `rules.notypedict`，**只减不增**。

  匹配前抹掉注释与字符串（`_ratchet.strip_noise`）。

退出码：0 = 通过；1 = 有新增命中，或基线已过期（需要收缩）。

用法：
    python scan/notypedict.py              # 门禁本体
    python scan/notypedict.py --update     # 收缩基线（只缩不扩）
    python scan/notypedict.py --selftest   # 反向自测
    python scan/notypedict.py --seed       # 一次性把当前实况写成基线（仅限新门禁落地时）
"""

import sys

from _ratchet import run_rule, seed_rule, selftest

RULE = "notypedict"

if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest(RULE))
    if "--seed" in sys.argv:
        sys.exit(seed_rule(RULE))
    sys.exit(run_rule(RULE, "--update" in sys.argv))
