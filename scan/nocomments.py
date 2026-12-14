#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
nocomments.py —— 不许再往 Swift 源码里写解释性注释

为什么需要它：

  本项目的约定写在 `docs/archive/REFACTOR_PLAN_2026-12-02.md` §1.6：**不写代码注释**，
  设计决策写 `docs/ADR/`，代码靠命名与类型自解释。

  理由不是「注释没用」，而是注释有一个别的文档都没有的坏处：**它会过期**。
  注释说「这里是错的」，代码改成对的时候注释还在 —— 于是读代码的人先读到一句
  假话，再自己验证一遍。一句话的成本是一行，代价是每个读者都得多做一遍。

  仓库里现存的解释性注释是**历史债**，不是范式：它们记录的是一次次重构当时的想法，
  而那些想法有的已经改掉了。清历史债是另一批专门的活（先把内容搬进 ADR 再删），
  不在这里顺手做 —— 删注释不改变任何行为，却会让 diff 大到看不出真正改了什么。

判据：
  · 范围：`CarKeeper/CarKeeper/` 与 `CarKeeper/Tests/`。
  · 命中：注释（`//` 与 `/* */`），**字符串感知的扫描** ——
    `https://example.com` 里的 `//` 与 `NSLog("a//b")` 里的 `//` 都不算注释。
  · `// MARK:` 这类导航注释**不算**（它是 Xcode 的分区跳转，不承载解释）。
  · 基线：`scan/ratchet.json` 的 `rules.nocomments`，按文件记条数。**只减不增**。

退出码：0 = 通过；1 = 有新增命中，或基线已过期（需要收缩）。

用法：
    python scan/nocomments.py              # 门禁本体
    python scan/nocomments.py --update     # 收缩基线（只缩不扩）
    python scan/nocomments.py --selftest   # 反向自测：注入违规必须能报出来
"""

import sys

from _ratchet import run_rule, seed_rule, selftest

RULE = "nocomments"

if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest(RULE))
    if "--seed" in sys.argv:
        sys.exit(seed_rule(RULE))
    sys.exit(run_rule(RULE, "--update" in sys.argv))
