#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
featsize.py —— Feature 视图不许再变胖（上限棘轮）

为什么需要它：

  审计 Batch 5 的验收口径是「Feature 视图 ≤400 行」，而现状是：

      ChargeView 556 / HealthDataView 535 / TripsEventsView 521
      MapSpineView 502 / LoginView 501 / VehicleView 493
      RawDataSection 444 / MessagesSection 443

  「≤400」是个好目标，但**直接拿它当判据会立刻红** —— 而一个一上线就红的门禁，
  会被立刻改成豁免，于是它连一次都没真正拦过东西。

  所以这里用的是**上限棘轮**：上限记在 `scan/ratchet.json` 的 `ceilings.featsize`，
  初始值 = 当前最大值（556）。任何 Feature 文件超过上限 → 红。
  于是：
    · 拆文件 → 上限跟着降（`--update` 把它降到当前最大值）；
    · 新文件 → 超过上限就红；
    · 老文件变胖 → 超过上限就红（这一条是「只减不增」的真正含义：
      光把文件拆小了没用，还得**不许它再长回去**）。

  这跟 `notypedict` 那种「按命中次数记基线」是两种不同的棘轮：
  那里数的是「有几处」，这里数的是「有多大」。后者防的是同一种债务换一种形式复发。

  顺带说明为什么只管 Features：`Features/` 是用户看得见的部分，也是行数增长最快的
  部分（其余层是模型与工具，长得慢）。审计要拆的 6 个文件全在 Features/ 里。

退出码：0 = 通过；1 = 有文件超上限。

用法：
    python scan/featsize.py              # 门禁本体
    python scan/featsize.py --update     # 把上限收缩到当前最大值（只缩不扩）
    python scan/featsize.py --selftest   # 反向自测：注入超上限文件必须报出来
"""

import io
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASELINE = os.path.join(ROOT, "scan", "ratchet.json")
SCOPE = os.path.join("CarKeeper", "CarKeeper", "Features")
TARGET = 400


def read_baseline():
    if not os.path.isfile(BASELINE):
        return {}
    with io.open(BASELINE, encoding="utf-8") as f:
        return json.load(f)


def save_baseline(data):
    with io.open(BASELINE, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=True)
        f.write("\n")


def line_counts():
    out = {}
    base = os.path.join(ROOT, SCOPE)
    if not os.path.isdir(base):
        return out
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = [d for d in dirnames if d != "Resources"]
        for fn in filenames:
            if not fn.endswith(".swift"):
                continue
            p = os.path.join(dirpath, fn)
            with io.open(p, encoding="utf-8", errors="replace") as f:
                n = len(f.read().splitlines())
            rel = os.path.relpath(p, ROOT).replace(os.sep, "/")
            out[rel] = n
    return out


def over_ceiling(counts, ceiling):
    return sorted([(p, n) for p, n in counts.items() if n > ceiling], key=lambda kv: -kv[1])


def selftest():
    """反向自测：临时写一个超上限的 Feature 文件，必须被报出来；随后删除。"""
    baseline = read_baseline()
    ceiling = (baseline.get("ceilings") or {}).get("featsize")
    if ceiling is None:
        print("❌ 反向自测失败：基线里没有 ceilings.featsize，无法注入探针")
        return 1
    probe_rel = os.path.join(SCOPE, "__FeatsizeProbe.swift").replace(os.sep, "/")
    probe_abs = os.path.join(ROOT, probe_rel)
    body = "\n".join("let featsizeProbeLine%d = %d" % (i, i)
                     for i in range(ceiling + 5)) + "\n"
    try:
        with io.open(probe_abs, "w", encoding="utf-8") as f:
            f.write(body)
        try:
            counts = line_counts()
            bad = over_ceiling(counts, ceiling)
        finally:
            if os.path.exists(probe_abs):
                os.remove(probe_abs)
        hit = [p for p, n in bad if p == probe_rel]
        if not hit:
            print("❌ 反向自测失败：注入了 %d 行的探针却没报出来" % (ceiling + 5))
            return 1
        print("✅ 反向：注入探针已报出（%s，%d 行 > 上限 %d）"
              % (probe_rel, ceiling + 5, ceiling))
        print("   探针文件已删除，仓库回到注入前状态。")
        return 0
    finally:
        if os.path.exists(probe_abs):
            os.remove(probe_abs)


def main(argv):
    update = "--update" in argv
    counts = line_counts()
    if not counts:
        print("❌ 扫不到任何 Feature 文件 —— 检查范围是空的")
        return 1

    baseline = read_baseline()
    ceilings = baseline.setdefault("ceilings", {})
    ceiling = ceilings.get("featsize")
    current_max = max(counts.values())
    biggest = max(counts.items(), key=lambda kv: kv[1])

    print("【featsize】Feature 视图不许再变胖（上限棘轮）")
    print("  范围：%s（%d 个文件）" % (SCOPE.replace(os.sep, "/"), len(counts)))
    print("  当前最大：%s（%d 行）" % (biggest[0], biggest[1]))

    if ceiling is None:
        if not update:
            print("")
            print("❌ 基线里没有 ceilings.featsize —— 上限还没定。")
            print("   跑 `python scan/featsize.py --update` 把它定成当前最大值（%d）。" % current_max)
            return 1
        ceilings["featsize"] = current_max
        baseline["ceilings"] = ceilings
        save_baseline(baseline)
        print("")
        print("✅ 上限已定：%d 行（当前最大值 %s）。" % (current_max, biggest[0]))
        print("   从现在起它只降不升 —— 拆文件之后跑 `--update` 把它降下来。")
        return 0

    print("  上限：%d 行（目标 %d 行）" % (ceiling, TARGET))

    over = over_ceiling(counts, ceiling)
    if over:
        print("")
        print("❌ 有 %d 个文件超上限 —— 这是本次要拦的东西：" % len(over))
        for p, n in over:
            print("   %s：%d 行（上限 %d）" % (p, n, ceiling))
        print("")
        print("   拆文件（拆完记得跑 `--update` 收缩上限），或者把上限调高 ——")
        print("   后者需要手改 scan/ratchet.json，那是个会被 review 看见的动作。")
        return 1

    above_target = sorted([(p, n) for p, n in counts.items() if n > TARGET], key=lambda kv: -kv[1])
    if above_target:
        print("")
        print("  还没到 ≤%d 的目标（%d 个文件超目标，拆完上限会跟着降）："
              % (TARGET, len(above_target)))
        for p, n in above_target:
            print("   %s：%d 行" % (p, n))

    if update:
        if current_max > ceiling:
            print("")
            print("❌ 当前最大值 %d 高于上限 %d —— 上限只能收缩，不能抬高。" % (current_max, ceiling))
            return 1
        if current_max == ceiling:
            print("")
            print("✅ 上限已经是 %d，无需收缩。" % ceiling)
            return 0
        ceilings["featsize"] = current_max
        baseline["ceilings"] = ceilings
        save_baseline(baseline)
        print("")
        print("✅ 上限已收缩：%d → %d（%s）。" % (ceiling, current_max, biggest[0]))
        return 0

    print("")
    print("  ✅ 没有文件超上限（上限 %d 行）。" % ceiling)
    return 0


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest())
    sys.exit(main(sys.argv))
