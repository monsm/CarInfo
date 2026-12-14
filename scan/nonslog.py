#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
nonslog.py —— NSLog 不许再增加（往 os.Logger 收）

为什么需要它：

  记分卡里的 `os_logger` 指标（用 os.Logger 的文件数，目标 ≥1）现在是 0，
  而 `NSLog` 还有 11 处。

  NSLog 的问题不在于「它会打日志」，而在于**它打不进系统日志索引**：
  真机上的日志要靠 Xcode 连着线才看得到，出问题时没人连着线，
  于是这些日志等于没写。os.Logger 走的是系统日志，崩溃报告与 Console 里都能捞到。

  但换 os.Logger 不是改一行 `import` 的事 —— 它要带上 subsystem/category，
  还要决定哪些内容属于隐私（`privacy` 标记）可以不落盘。
  换法还牵扯到「原来打的是给人看的调试信息，现在进的是长期留存的用户设备日志」，
  这件事本身值得单独一条 ADR（哪些内容能落盘、哪些不能）。

  所以这一条先只做**止血**：不许再增加 NSLog，剩下的逐个换。

判据：
  · 范围：`CarKeeper/CarKeeper/`。
  · 命中：`NSLog(` 调用（只认这一种写法）。
  · 基线：`scan/ratchet.json` 的 `rules.nonslog`。**只减不增**。

退出码：0 = 通过；1 = 有新增命中，或基线已过期（需要收缩）。

用法：
    python scan/nonslog.py              # 门禁本体
    python scan/nonslog.py --update     # 收缩基线（只缩不扩）
    python scan/nonslog.py --selftest   # 反向自测：注入违规必须能报出来
"""

import sys

from _ratchet import run_rule, seed_rule, selftest

RULE = "nonslog"

if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest(RULE))
    if "--seed" in sys.argv:
        sys.exit(seed_rule(RULE))
    sys.exit(run_rule(RULE, "--update" in sys.argv))
