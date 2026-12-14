#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
nocredinlog.py —— 日志里不许出现凭证或未经脱敏的 URL

为什么需要它：

  审计 §3.4 指出：token 现在是**进 URL 的** ——
  `Services/API.swift` 里有 `url += "&token=\\(TokenStore.currentToken())"`。
  而 URL 正是最容易被原样打进日志的东西：一次 `NSLog("REQ \\(url)")` 就把
  长期有效的凭证写进了设备日志 —— 系统崩溃报告、用户自己导出日志、
  备份与转发，都会把它带走。

  仓库里已经有脱敏工具（`APIClient.redactedURL(_:)`、`RawLogStore.redact(_:)`、
  `RawLogStore.shortURL(_:)`），所以现有代码是干净的。这条门禁的作用是
  **守住**这个干净：任何日志调用只要提到 URL 或凭证，就必须经过脱敏函数。

判据：
  · 范围：`CarKeeper/CarKeeper/`。
  · 命中：日志调用（`NSLog` / `print` / `debugPrint` / `os_log` / `Logger` 的
    `.error` 等方法）的实参里
      · 出现凭证关键字（`token=` / `pin=` / `password=` / `secret=` /
        `authorization` / `access_token` / `refresh_token` / `car_token`），或
      · 提到 URL（`url`）而**没有**任何脱敏函数名
        （`redactedURL` / `redact(` / `shortURL(` / `maskedToken`）与之同行。
  · 基线：`scan/ratchet.json` 的 `rules.nocredinlog`。**只减不增**。
    （当前基线应为 0 条 —— 这是一条零容忍的门禁。）

退出码：0 = 通过；1 = 有新增命中，或基线已过期（需要收缩）。

用法：
    python scan/nocredinlog.py              # 门禁本体
    python scan/nocredinlog.py --update     # 收缩基线（只缩不扩）
    python scan/nocredinlog.py --selftest   # 反向自测：注入违规必须能报出来
"""

import sys

from _ratchet import run_rule, seed_rule, selftest

RULE = "nocredinlog"

if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest(RULE))
    if "--seed" in sys.argv:
        sys.exit(seed_rule(RULE))
    sys.exit(run_rule(RULE, "--update" in sys.argv))
