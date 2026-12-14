#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
adrgate.py —— 决策记录（ADR）必须真的写下来，而且必须能被别人找到

为什么需要它：

  审计 §4.6 的结论是：「决策写进 `docs/` 而不是代码注释」这条项目约定**失效了** ——
  不是因为有人不守规矩，而是因为**没有任何东西检查它**。三轮审计里，
  「待拍板决策」始终停在待拍板（审计 §7 列的 6 条，用户一条都没答），
  而每次「没人拍板」的后果都不是报错，而是**下一轮接着问同一遍**。

  这正是这个仓库最熟的一种失败模式：没有门禁的地方，债务只会增长。
  ADR 就是决策的「门禁面」——它让「这个决定做了没有」变成一个能自动回答的事实。

  它守四件事：
    ① 每条 ADR 有**结构**：背景 / 决策 / 取舍 / 后果 / 可逆性 / 验证。
       没有取舍的决策不是决策，是结论；没有可逆性的决策没人敢执行。
    ② 编号**连续且不重号**（`ADR-0001`…），重号会让「哪一份是新的」变成猜。
    ③ 审计里「待拍板」的每一条决策，都**有**对应的 ADR ——
       允许 ADR 里写「默认选择，待确认」，但不允许**没有**。
       「还没定」与「忘了记」在输出上长得一模一样，所以要分开。
    ④ `docs/README.md` 索引里能看到**每一份** ADR 与审计文档 ——
       文档存在但没人找得到，等于不存在。

退出码：0 = 通过；1 = 有缺失。

用法：
    python scan/adrgate.py
    python scan/adrgate.py --selftest   # 反向自测：缺小节的探针 ADR 必须被报出来
"""

import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADR_DIR = os.path.join(ROOT, "docs", "ADR")
DOCS_INDEX = os.path.join(ROOT, "docs", "README.md")
ADR_NAME = re.compile(r"^ADR-(\d{4})-([a-z0-9-]+)\.md$")

SECTIONS = ["背景", "决策", "取舍", "后果", "可逆性", "验证"]

DECISIONS = [
    ("6.1", "CI 测试预算", "ADR-0004-ci-test-budget.md"),
    ("6.2", "服务端契约（token header / PIN body）", "ADR-0005-server-contract.md"),
    ("6.5", "控车「成功」定义", "ADR-0006-control-success-semantics.md"),
    ("6.6", "数据迁移 + 文档清理", "ADR-0007-data-migration-and-doc-cleanup.md"),
    ("6.7", "本地化", "ADR-0008-localization.md"),
]

MUST_INDEX = [
    "REFACTOR_AUDIT_2026-12-02.md",
    "REFACTOR_AUDIT_2026-12-04.md",
    "REFACTOR_PLAN_2026-12-02.md",
]


def read(path):
    with io.open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def collect_problems():
    """跑一遍全部判据，返回问题清单（不打印）。"""
    problems = []
    if not os.path.isdir(ADR_DIR):
        return ["没有 docs/ADR/ 目录 —— 决策记录没有落盘的地方"], []

    files = sorted(f for f in os.listdir(ADR_DIR) if f.endswith(".md"))
    numbers = {}
    for fn in files:
        m = ADR_NAME.match(fn)
        if not m:
            problems.append("%s 的文件名不合规（应为 ADR-NNNN-slug.md，编号四位、slug 小写）" % fn)
            continue
        n = int(m.group(1))
        if n in numbers:
            problems.append("编号 %04d 重号：%s 与 %s" % (n, numbers[n], fn))
        numbers[n] = fn
        text = read(os.path.join(ADR_DIR, fn))
        heads = "\n".join(re.findall(r"^#{1,6}\s*(.+)$", text, re.M))
        missing = [s for s in SECTIONS if s not in heads]
        if missing:
            problems.append("%s 缺小节：%s" % (fn, "、".join(missing)))
        if not re.search(r"状态[：:]", text):
            problems.append("%s 没有「状态」字段（已决 / 待确认 / 已废弃）" % fn)

    if numbers:
        expect = list(range(1, max(numbers) + 1))
        gap = [n for n in expect if n not in numbers]
        if gap:
            problems.append("编号不连续，缺 %s"
                            % "、".join("%04d" % n for n in gap))

    for _num, name, expect_file in DECISIONS:
        if expect_file not in files:
            problems.append("审计 §7 的决策 %s（%s）还没有 ADR：%s"
                            % (_num, name, expect_file))

    if not os.path.isfile(DOCS_INDEX):
        problems.append("没有 docs/README.md —— 文档写下来了但没人找得到")
    else:
        index = read(DOCS_INDEX)
        for fn in files:
            if fn not in index:
                problems.append("docs/README.md 里没有提到 %s" % fn)
        for doc in MUST_INDEX:
            if doc not in index:
                problems.append("docs/README.md 里没有提到 %s" % doc)

    return problems, files


def main():
    print("【adrgate】决策记录必须写下来，而且必须能被找到")
    problems, files = collect_problems()
    if not os.path.isdir(ADR_DIR):
        print("❌ " + problems[0])
        return 1
    print("  docs/ADR/：%d 份" % len(files))
    for fn in files:
        print("  %s" % fn)
    print("")
    if problems:
        print("❌ 有 %d 处缺失：" % len(problems))
        for p in problems:
            print("   %s" % p)
        print("")
        print("   「还没定」与「忘了记」在输出上长得一模一样 —— 所以要分开记。")
        return 1
    print("✅ 决策记录齐全：%d 份 ADR，结构完整、编号连续、索引可查。" % len(files))
    return 0


def selftest():
    """反向自测：写一份缺小节的探针 ADR，必须被报出来；随后删掉。"""
    probe = os.path.join(ADR_DIR, "ADR-0000-selftest-probe.md")
    if os.path.exists(probe):
        os.remove(probe)
    try:
        with io.open(probe, "w", encoding="utf-8") as f:
            f.write("# 探针\n\n- 状态：已决\n\n## 背景\n\n只有背景，没有别的。\n")
        try:
            problems, _files = collect_problems()
        finally:
            if os.path.exists(probe):
                os.remove(probe)
        hit = [p for p in problems if "ADR-0000-selftest-probe.md" in p]
        if not hit:
            print("❌ 反向自测失败：缺小节的探针没被报出来")
            return 1
        print("✅ 反向：缺小节的探针已报出（%d 条：%s）" % (len(hit), hit[0]))
        print("   探针文件已删除，仓库回到注入前状态。")
        return 0
    finally:
        if os.path.exists(probe):
            os.remove(probe)


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest())
    sys.exit(main())
