#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
nodirectdata.py —— Features 不许直连数据层

为什么需要它：

  这一层的分寸决定了这个 App 以后好不好改。现状是 50 个 Feature 文件里
  有 30 个直接去够 `AppStore.shared`、去构造 `APIClient`、去读 `UserDefaults` ——
  也就是说「这个页面到底依赖了谁」这件事，只存在于某个 .swift 文件的某一行里，
  没有任何一处能一眼看全。

  后果不是「风格不好」，是三件具体的事：
    · 拿不到替身：离线态、预览态、单元测试里的假数据都接不上，
      页面逻辑只能靠真网络跑一遍才能验；
    · 拿不到真值：`AppStore.shared` 是全局单例，谁改了它，全 App 都跟着变，
      而「谁改的」没有第二份记录；
    · 改一处塌一片：因为依赖关系是隐式的，一次「顺手」的重构能连累半个界面。

  方向应该是 Features → State → Data。Features 只该说「我要看车况」，
  不该知道车况是从 `APIClient` 的哪个端点来的、也不该自己决定缓存写在哪。

判据：
  · 范围：`CarKeeper/CarKeeper/Features/`。
  · 命中三种直连：
      `AppStore.shared` —— 绕过 Store 直接摸全局状态；
      `APIClient`       —— 视图层自己发网络请求；
      `UserDefaults`    —— 视图层自己读写偏好（键的归属由 `scan/localstore.py` 另有一条守着）。
  · 基线在 `scan/ratchet.json` 的 `rules.nodirectdata`，**只减不增**。

  匹配前抹掉注释与字符串（`_ratchet.strip_noise`）——
  `Features/Dev/DevView.swift` 是排障页，它界面上的字里本来就有「缓存」，
  那不是代码里的直连。

退出码：0 = 通过；1 = 有新增命中，或基线已过期（需要收缩）。

用法：
    python scan/nodirectdata.py              # 门禁本体
    python scan/nodirectdata.py --update     # 收缩基线（只缩不扩）
    python scan/nodirectdata.py --selftest   # 反向自测
    python scan/nodirectdata.py --seed       # 一次性把当前实况写成基线（仅限新门禁落地时）
"""

import sys

from _ratchet import run_rule, seed_rule, selftest

RULE = "nodirectdata"

if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest(RULE))
    if "--seed" in sys.argv:
        sys.exit(seed_rule(RULE))
    sys.exit(run_rule(RULE, "--update" in sys.argv))
