#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
selftestcover.py —— 有 --selftest 的门禁必须真的被 CI 自测

为什么需要它：

  `featsize` 与 `adrgate` 上线时都没有 `--selftest`，而 ADR-0003 的正文里
  已经写着「七条棘轮门禁各有 --selftest」——**文档说做了，代码没做**。
  正是本仓库最熟的那类坑：没有任何东西检查「自测到底在不在」。

  更隐蔽的一半是：有了 `--selftest` 但如果工作流的自测步骤没调用它，
  那它跟没有一样（一条从未被观察到变红的门禁，与永远绿的门禁输出一模一样）。
  所以判据必须同时看**脚本里有没有**与**CI 里跑不跑**。

判据：
  ① `scan/_ratchet.py` 的 `RULES` 中，每条规则 `<rule>`：
     · `scan/<rule>.py` 必须存在且源码里含 `--selftest`；
     · 工作流的自测步骤里必须有 `scan/<rule>.py --selftest` 的调用。
  ② `scan/` 下任何非 `_` 前缀的脚本，只要源码里含 `--selftest`，
     就必须在工作流里被以 `--selftest` 调用（否则自测是死代码）。

退出码：0 = 通过；1 = 有缺口。

用法：
    python scan/selftestcover.py
    python scan/selftestcover.py --selftest   # 反向自测：用假数据验证能报出缺口
"""

import io
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCAN = os.path.join(ROOT, "scan")
WORKFLOW = os.path.join(ROOT, ".github", "workflows", "ios-build.yml")


def rule_names():
    """从 _ratchet.RULES 读棘轮规则名（单一真源，不抄列表）。"""
    if SCAN not in sys.path:
        sys.path.insert(0, SCAN)
    from _ratchet import RULES
    return sorted(RULES)


def audit_texts(texts, wf_text, rules):
    """真判据。texts: {脚本文件名: 源码文本}，wf_text: 工作流全文。

    拆成纯函数是为了 `--selftest` 能用假数据验证判据本身——
    不必真的往仓库里写假脚本。
    """
    problems = []
    for rule in sorted(rules):
        fn = rule + ".py"
        if fn not in texts:
            problems.append("棘轮规则 %s 没有对应的 scan/%s" % (rule, fn))
            continue
        if "--selftest" not in texts[fn]:
            problems.append("scan/%s 是棘轮规则 %s 的门禁，但源码里没有 --selftest" % (fn, rule))
        if ("scan/%s.py --selftest" % rule) not in wf_text:
            problems.append("工作流的自测步骤没有调用 scan/%s.py --selftest" % rule)
    for fn in sorted(texts):
        txt = texts[fn]
        if fn.startswith("_") or "--selftest" not in txt:
            continue
        if ("scan/%s --selftest" % fn) not in wf_text:
            problems.append("scan/%s 支持 --selftest，但工作流没有调用它（自测是死代码）" % fn)
    return problems


def collect():
    texts = {}
    if os.path.isdir(SCAN):
        for fn in sorted(os.listdir(SCAN)):
            if fn.endswith(".py") and not fn.startswith("_"):
                with io.open(os.path.join(SCAN, fn), encoding="utf-8", errors="replace") as f:
                    texts[fn] = f.read()
    wf = ""
    if os.path.isfile(WORKFLOW):
        with io.open(WORKFLOW, encoding="utf-8", errors="replace") as f:
            wf = f.read()
    return audit_texts(texts, wf, rule_names())


def selftest():
    texts = {
        "alpha.py": "if '--selftest' in sys.argv:\n    pass\n",
        "beta.py": "x = 1\n",
        "gamma.py": "if '--selftest' in sys.argv:\n    pass\n",
    }
    wf = "python3 scan/alpha.py --selftest\n"
    probs = audit_texts(texts, wf, ["alpha", "beta"])
    joined = "\n".join(probs)
    ok = ("beta.py" in joined and "beta.py --selftest" in joined and "gamma.py" in joined)
    if not ok:
        print("❌ 反向自测失败：假数据里的三个缺口没有全部报出来")
        print(joined)
        return 1
    print("✅ 反向：三个缺口（规则缺 --selftest / 工作流没调用 / 死代码自测）都已报出")
    return 0


def main():
    problems = collect()
    print("【selftestcover】有 --selftest 的门禁必须在 CI 里真的被自测")
    if problems:
        print("❌ 有 %d 处缺口：" % len(problems))
        for p in problems:
            print("   " + p)
        return 1
    print("✅ 每个棘轮规则的门禁都有 --selftest，且工作流的自测步骤都调用了它们。")
    return 0


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest())
    sys.exit(main())
