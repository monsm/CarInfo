#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
_ratchet.py —— 「债务只减不增」的棘轮

为什么需要它（这是三轮审计共同指向的那件事）：

  2026-12-02 与 2026-12-04 两轮审计都点了同一处：**上一轮点名的五个结构性问题，
  五个全在**，而同期代码还在长胖 —— `[String: Any]` 从 173 涨到 177，
  `UserDefaults` 在 Features 里从 6 涨到 16，测试数从 74 涨到 88，
  但**风险最高的三个模块（token 刷新、命令状态机、缓存合并）一个特征测试都没有**。

  这不是「没人看见」。审计文档写得比任何人都清楚。
  真正的原因是：**在没有门禁的地方，债务只会增长。**
  每一处坏味道都要靠「下一次有人想起来」来修，而那个「有人」在 24 个提交里
  一共出现了几次 —— 审计的结论是：局部工艺有人做，结构性工程没有人做。

  所以这一层做的事很单一：**把「不许新增」变成 CI 会拦的判据。**
  判据用「基线白名单 + 只减不增」的棘轮形式：现存的那批坏味道记进基线（不假装它不存在），
  但基线里的数字**只允许变小**。于是：

    · 新增一处 → 超出基线 → CI 红（这是本文件存在的全部理由）；
    · 修掉一处 → 低于基线 → CI 提示收缩基线（棘轮只往一个方向转）；
    · 基线里的条目失效（文件被删、写法被换）→ 同样提示收缩（白名单不许养僵尸条目）。

  为什么基线用「计数」而不是「行号」：
  行号会漂 —— 任何人在文件上方插三行，白名单就全废了，于是白名单会被人当成噪声随手改掉，
  棘轮就散了。计数 + 文件路径稳定：文件改名/搬家会让基线整条失效（**这是故意让它失效的** ——
  搬一次家就要重新看一眼那份债），而日常增删代码不会。

  为什么 `--update` 只允许收缩、不允许扩张：
  如果 `--update` 能把新增的违规也写进基线，那它就成了一台「一键把红变绿」的机器，
  棘轮就成了摆设。所以 `--update` 的语义被写死成：
    · 基线里已有的条目 → 允许改成更小的数；
    · 当前存在、基线里没有的条目 → **拒绝写入**，并且仍然判红；
    · 基线里有、当前不存在的条目 → 删除（债还清了）。
  换句话说：**新增一处违规，必须有人去改代码，不能靠改基线蒙混过关。**
  真要新增一条「合法的例外」，只能手改 `scan/ratchet.json` ——
  那是一个显眼的、会被 review 看见的动作，这正是它应有的代价。

数据格式（`scan/ratchet.json`）：

    {
      "version": 1,
      "rules": {
        "<规则名>": {
          "<相对路径>|<命中标签>": <次数>,
          ...
        }
      },
      "scorecard": { ... }
    }

本文件是共享模块（`_` 前缀），不是门禁；`scan/paths.py` 明确把 `_` 前缀的模块排除在
「必须被工作流点名」之外，所以它不需要进 CI 清单。
"""

import io
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASELINE = os.path.join(ROOT, "scan", "ratchet.json")

APP_ROOTS = [
    os.path.join("CarKeeper", "CarKeeper"),
    os.path.join("CarKeeper", "Services"),
    os.path.join("CarKeeper", "Design"),
]


def _rel(path):
    return os.path.relpath(path, ROOT).replace(os.sep, "/")


def strip_noise(src):
    """把注释与字符串字面量换成空白 —— 判据只看**代码**。

    为什么必须抹掉字符串：`Features/Dev/DevView.swift` 是排障页，
    它的界面文案里本来就有「缓存」这两个字；而 `Design/Tokens.swift` 里
    到处是中文文案常量。把它们算成「代码里出现了 UserDefaults」是噪声，
    而噪声一多，门禁就没人看了 —— 这正是所有静态检查器死掉的方式。
    """
    out = []
    i = 0
    n = len(src)
    while i < n:
        c = src[i]
        if c == "/" and i + 1 < n and src[i + 1] == "/":
            j = src.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i))
            i = j
        elif c == "/" and i + 1 < n and src[i + 1] == "*":
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append("".join("\n" if ch == "\n" else " " for ch in src[i:j]))
            i = j
        elif c == '"':
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == '"':
                    j += 1
                    break
                j += 1
            out.append("".join("\n" if ch == "\n" else " " for ch in src[i:j]))
            i = j
        else:
            out.append(c)
            i += 1
    return "".join(out)


def swift_files():
    """App 会编译的全部 .swift（相对仓库根的路径 → 去掉注释与字符串后的源码）。

    目录清单与 `project.yml` 声明的三个源码根一致；`scan/paths.py` 守着那份声明，
    所以这里不需要再抄一份「哪些目录算数」的判据 —— 抄一份就会漂。
    """
    out = {}
    for root in APP_ROOTS:
        base = os.path.join(ROOT, root)
        if not os.path.isdir(base):
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = [d for d in dirnames if d != "Resources"]
            for fn in filenames:
                if not fn.endswith(".swift"):
                    continue
                p = os.path.join(dirpath, fn)
                raw = io.open(p, encoding="utf-8", errors="replace").read()
                out[_rel(p)] = strip_noise(raw)
    return out


def scope_files(srcs, scopes):
    """按前缀挑出范围内的文件（scopes 是相对仓库根的目录前缀列表）"""
    return {k: v for k, v in srcs.items() if any(k.startswith(s) for s in scopes)}


RULES = {
    "nosingleton": {
        "title": "Features / Stores 里不许有全局单例",
        "scopes": [
            "CarKeeper/CarKeeper/Features/",
            "CarKeeper/CarKeeper/Stores/",
        ],
        "patterns": [
            (r"\bstatic\s+(?:let|var)\s+shared\b", "static let shared"),
        ],
        "why": (
            "全局单例的真正病根不是「单例多」，而是**没有组合根**：没有一处地方"
            "负责把依赖装配起来，于是每个类型都得自己去够那个全局实例，"
            "于是它既没法被替换、也没法被测试。"
            "Features 与 Stores 里的单例是最该先拆掉的一批 —— "
            "视图层不该拥有「全局唯一」这种东西。"
        ),
    },
    "nodirectdata": {
        "title": "Features 不许直连数据层",
        "scopes": [
            "CarKeeper/CarKeeper/Features/",
        ],
        "patterns": [
            (r"\bAppStore\s*\.\s*shared\b", "AppStore.shared"),
            (r"\bAPIClient\b", "APIClient"),
            (r"\bUserDefaults\b", "UserDefaults"),
        ],
        "why": (
            "视图直连数据层，等于把「取数」与「取完数之后干什么」焊在一起："
            "于是同一个功能没法在别的数据来源下复用（比如离线态、预览态、测试替身），"
            "也没法证明它到底依赖了谁 —— 依赖关系只存在于某个 .swift 文件的某一行里。"
            "方向应该是 Features → State → Data，而不是 Features 直接摸 Data。"
        ),
    },
    "notypedict": {
        "title": "业务层不许用 [String: Any] 承载数据",
        "scopes": [
            "CarKeeper/CarKeeper/Features/",
            "CarKeeper/CarKeeper/Stores/",
            "CarKeeper/CarKeeper/Models/",
            "CarKeeper/CarKeeper/Services/",
            "CarKeeper/Services/",
        ],
        "patterns": [
            (r"\[\s*String\s*:\s*Any\s*\??\s*\]", "[String: Any]"),
        ],
        "why": (
            "`[String: Any]` 是把编译期能查出来的问题推到运行期：键写错、类型变了、"
            "字段改名，都不报错，只在某个用户走到那一条分支时才崩。"
            "字典只允许出现在两个地方 —— Data 层的解码容器，与调试页的原始转储。"
            "这两处之外每多一处，边界就薄一分。"
        ),
    },
}


def load_baseline():
    if not os.path.isfile(BASELINE):
        return {"version": 1, "rules": {}, "scorecard": {}}
    with io.open(BASELINE, encoding="utf-8") as f:
        return json.load(f)


def save_baseline(data):
    with io.open(BASELINE, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=True)
        f.write("\n")


def compile_rule(rule):
    """把规则里的正则编译好，并给出「命中标签」"""
    out = []
    for rx, label in rule["patterns"]:
        out.append((re.compile(rx), label))
    return out


def collect(rule_name):
    """跑一遍规则，返回 {key: 次数} 与 {key: [(文件, 行号, 命中文本), ...]}"""
    rule = RULES[rule_name]
    srcs = scope_files(swift_files(), rule["scopes"])
    pats = compile_rule(rule)
    counts = {}
    hits = {}
    for path, src in sorted(srcs.items()):
        lines = src.split("\n")
        for rx, label in pats:
            for m in rx.finditer(src):
                line = src.count("\n", 0, m.start()) + 1
                text = lines[line - 1].strip() if line - 1 < len(lines) else ""
                key = "%s|%s" % (path, label)
                counts[key] = counts.get(key, 0) + 1
                hits.setdefault(key, []).append((path, line, text))
    return counts, hits


def compare(baseline_counts, current_counts):
    """分成两类：涨了（红）与跌了（红，但方向是「请收缩基线」）"""
    growth, shrink = [], []
    for key, cur in sorted(current_counts.items()):
        old = baseline_counts.get(key)
        if old is None:
            growth.append((key, 0, cur))
        elif cur > old:
            growth.append((key, old, cur))
        elif cur < old:
            shrink.append((key, old, cur))
    for key, old in sorted(baseline_counts.items()):
        if key not in current_counts:
            shrink.append((key, old, 0))
    return growth, shrink


def run_rule(rule_name, update=False):
    """门禁主体。返回退出码：0 = 通过。"""
    rule = RULES[rule_name]
    baseline = load_baseline()
    rules = baseline.setdefault("rules", {})
    base_counts = rules.get(rule_name, {})
    counts, hits = collect(rule_name)

    growth, shrink = compare(base_counts, counts)

    print("【%s】%s" % (rule_name, rule["title"]))
    print("  范围：%s" % "、".join(rule["scopes"]))
    print("  理由：%s" % rule["why"])
    print("  基线：%d 条白名单条目 / 当前命中 %d 处"
          % (len(base_counts), sum(counts.values())))

    if growth:
        print("")
        print("❌ 新增了 %d 处基线之外的命中 —— 这是本次要拦的东西：" % len(growth))
        for key, old, cur in growth:
            path, label = key.split("|", 1)
            print("   %s" % key)
            print("      基线 %d 处 → 现在 %d 处" % (old, cur))
            for p, line, text in hits.get(key, [])[:5]:
                print("      %s:%d" % (p, line))
                print("        %s" % text)
            if len(hits.get(key, [])) > 5:
                print("      …… 还有 %d 处" % (len(hits[key]) - 5))
        print("")
        print("   要么改代码把它去掉，要么手改 scan/ratchet.json ——")
        print("   `--update` 只收缩不扩张，所以它不会替你把这几条写进白名单。")

    if shrink:
        print("")
        print("❌ 有 %d 处基线已经过期（债还了 / 写法换了）—— 棘轮只往一个方向转：" % len(shrink))
        for key, old, cur in shrink:
            print("   %s：基线 %d → 实际 %d" % (key, old, cur))
        print("")
        print("   跑 `python scan/%s.py --update` 收缩基线（它只收缩，不扩张）。" % rule_name)

    if update:
        # 只收缩：基线里已有的条目允许变小；新出现的条目一律不收。
        new = {}
        for key, old in base_counts.items():
            cur = counts.get(key, 0)
            if cur > old:
                continue
            if cur <= 0:
                continue
            new[key] = cur
        rules[rule_name] = new
        baseline["rules"] = rules
        save_baseline(baseline)
        print("")
        print("   基线已收缩：%d 条 → %d 条。" % (len(base_counts), len(new)))
        if growth:
            print("   ⚠️ 但新增的 %d 处**没有**被写进基线 —— 那必须改代码。" % len(growth))
            return 1
        print("   ✅ 基线只减不增。")
        return 0

    if growth or shrink:
        print("")
        print("   结论：%s" % ("有新增，红" if growth else "基线过期，红"))
        return 1

    print("  ✅ 无新增，且基线与实际一致（%d 条）" % len(base_counts))
    return 0


def seed_rule(rule_name):
    """一次性把当前实况写成基线。

    与 `--update` 的区别必须说清楚：
      · `--update` **只收缩** —— 它是棘轮的日常动作，跑了它也不许新增豁免；
      · `--seed` 是一次性初始化 —— 把「现在到底欠了多少」如实记下来，
        不假装干净，但从此以后只准减、不准增。

    什么时候才允许用：一条新门禁刚加进来的那一刻（那时必须承认现状），
    以及基线文件被误删需要重建的时候。
    它不该被用来「把红变绿」—— 那正是 `--update` 拒绝做的事。
    """
    counts, _hits = collect(rule_name)
    baseline = load_baseline()
    rules = baseline.setdefault("rules", {})
    old = rules.get(rule_name, {})
    rules[rule_name] = dict(counts)
    baseline["rules"] = rules
    save_baseline(baseline)
    print("【%s】基线已写入：%d 条 → %d 条（命中 %d 处）"
          % (rule_name, len(old), len(counts), sum(counts.values())))
    for key in sorted(counts):
        if old.get(key) != counts[key]:
            print("   %s：%s → %d" % (key, old.get(key, "（新增）"), counts[key]))
    print("   从现在起，这条基线只减不增。")
    return 0


def selftest(rule_name):
    """反向自测：注入一处基线之外的违规，必须被报出来。

    为什么每个门禁都要有这一步（`scan/access.py` 早就是这个做法）：
    一条从未被观察到变红的门禁，与一条永远绿的门禁，在输出上长得一模一样。
    「它能拦住一次人为新增」是审计给出的验收口径，不能只是写在文档里。
    """
    rule = RULES[rule_name]
    baseline = load_baseline()
    base_counts = baseline.get("rules", {}).get(rule_name, {})
    counts, _hits = collect(rule_name)

    probe_rel = "CarKeeper/CarKeeper/Features/__RatchetProbe.swift"
    probe_abs = os.path.join(ROOT, probe_rel)
    sample = {
        "nosingleton": "enum __RatchetProbe {\n    static let shared = __RatchetProbe()\n}\n",
        "nodirectdata": "enum __RatchetProbe {\n    static func f() { _ = AppStore.shared }\n}\n",
        "notypedict": "enum __RatchetProbe {\n    static let f: [String: Any] = [:]\n}\n",
    }[rule_name]

    try:
        with io.open(probe_abs, "w", encoding="utf-8") as f:
            f.write(sample)
        try:
            probe_counts, probe_hits = collect(rule_name)
        finally:
            os.remove(probe_abs)

        growth, _shrink = compare(base_counts, probe_counts)
        probe_growth = [g for g in growth if g[0].startswith(probe_rel)]
        if not probe_growth:
            print("❌ 反向自测失败：注入了探针却没报出来")
            return 1
        print("✅ 反向：注入探针已报出（%s）" % ", ".join(g[0].split("|")[1] for g in probe_growth))
        print("   探针文件已删除，仓库回到注入前状态。")
    finally:
        if os.path.exists(probe_abs):
            os.remove(probe_abs)
    return 0
