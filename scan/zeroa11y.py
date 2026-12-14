#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
zeroa11y.py —— Feature 文件不许一个可访问性修饰符都没有

为什么需要它：

  「零可访问性修饰符的 Feature 文件」是记分卡里权重最高的可访问性指标之一
  （`zero_a11y_files`，权重 2.0）。现状是 18 个 Feature 文件一个都没有。

  为什么卡「一个都没有」而不是「覆盖率」：覆盖率需要一个分母，
  而分母会被「多写几个修饰符」轻易做上去 —— 数字会变好，
  用户手里的 VoiceOver 未必变好。「一个都没有」是**下限**：
  它只要求每个功能页至少有一处替 VoiceOver 用户说话的地方，
  剩下的靠逐页补强。

  这 18 个文件多半是纯展示的 section 或卡片（那确实不需要标签），
  但也可能是真的忘了。分不清是哪种，就不能凭印象改 ——
  所以先让门禁**守住不再增加**，逐个补齐是另一批活（补的是真实的标签与播报，
  不是凑数）。

判据：
  · 范围：`CarKeeper/CarKeeper/Features/`。
  · 命中：整个文件里**没有一处** `.accessibility` 修饰符（按文件记一条）。
    注释与字符串里的字样不算（判据只看代码）。
  · 基线：`scan/ratchet.json` 的 `rules.zeroa11y`。**只减不增**。

退出码：0 = 通过；1 = 有新增命中，或基线已过期（需要收缩）。

用法：
    python scan/zeroa11y.py              # 门禁本体
    python scan/zeroa11y.py --update     # 收缩基线（只缩不扩）
    python scan/zeroa11y.py --selftest   # 反向自测：注入违规必须能报出来
"""

import sys

from _ratchet import run_rule, seed_rule, selftest

RULE = "zeroa11y"

if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest(RULE))
    if "--seed" in sys.argv:
        sys.exit(seed_rule(RULE))
    sys.exit(run_rule(RULE, "--update" in sys.argv))
