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

import _swift

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASELINE = os.path.join(ROOT, "scan", "ratchet.json")

APP_ROOTS = [
    os.path.join("CarKeeper", "CarKeeper"),
]


def _rel(path):
    return os.path.relpath(path, ROOT).replace(os.sep, "/")


def strip_noise(src):
    """把注释与字符串字面量换成空白 —— 判据只看**代码**。

    为什么必须抹掉字符串：`Features/Dev/DevView.swift` 是排障页，
    它的界面文案里本来就有「缓存」这两个字；而 `Design/Tokens.swift` 里
    到处是中文文案常量。把它们算成「代码里出现了 UserDefaults」是噪声，
    而噪声一多，门禁就没人看了 —— 这正是所有静态检查器死掉的方式。

    实现搬到了 `scan/_swift.py`：注释扫描需要同一套字符串感知的能力
    （`https://` 里的 `//` 不是注释），两份实现必然漂，所以只留一份。
    """
    return _swift.strip_noise(src)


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


SCAN_ROOTS = [
    os.path.join("CarKeeper", "CarKeeper"),
    os.path.join("CarKeeper", "Tests"),
    os.path.join("Packages"),
]

LOG_CALL = re.compile(
    r"\b(?:NSLog|print|debugPrint|os_log|os_log_with_type)\s*\("
    r"|\.(?:error|warning|info|debug|notice|fault)\s*\("
)
CRED_MARKERS = (
    "token=", "pin=", "password=", "passwd=", "secret=",
    "authorization", "access_token", "refresh_token", "car_token",
)
SANITIZERS = (
    "redactedurl", "redact(", "shorturl(", "maskedtoken", "masked(", "redacted",
)


def _scoped(rule):
    """规则范围内的文件 —— {仓库相对路径: 原文}（路径用 / 分隔）。"""
    srcs = _swift.iter_files(SCAN_ROOTS)
    return {p: s for p, s in srcs.items()
            if any(p.startswith(scope) for scope in rule["scopes"])}


def _collect_comments(rule):
    """每个文件里**解释性**注释的条数（`// MARK:` 这类导航注释不算）。

    为什么不算 MARK：`// MARK: -` 是在 Xcode 里跳转用的分区标记，
    它不承载解释。把它算进来，门禁就会开始管跳转点 ——
    那不是它该管的事，而一旦门禁管了不该管的事，它报的每一条都会被人手动豁免。
    """
    counts, hits = {}, {}
    for path, raw in sorted(_scoped(rule).items()):
        comments, _stripped = _swift.scan_source(raw)
        real = [(ln, tx) for (ln, tx, is_mark) in comments if not is_mark]
        if not real:
            continue
        key = "%s|comment" % path
        counts[key] = len(real)
        hits[key] = [(path, ln, tx.strip()[:110]) for (ln, tx) in real]
    return counts, hits


VIEW_DECL = re.compile(
    r"(?m)^\s*(?:public\s+|internal\s+|private\s+|fileprivate\s+|final\s+)*"
    r"(?:struct|class|enum)\s+\w+[^\n{]*:\s*(?:SwiftUI\.)?View\b")


def _declares_view(raw):
    """这个文件里有没有声明一个 SwiftUI 视图类型。

    为什么要有这一层（ADR-0010 第 7 条）：判据要数的是「**页面**没有替
    VoiceOver 用户说话」，不是「这个文件里没有 accessibility 字样」。
    之前的范围里混着 9 个不是视图的文件（`CommandCenter`、`MapSpineData`、
    `SiriShortcuts` 等）—— 给它们加修饰符既没有用户价值，又让门禁失去可信度。
    """
    return bool(VIEW_DECL.search(raw))


def _collect_zero_a11y(rule):
    """声明了 SwiftUI 视图、却一处 `.accessibility` 修饰符都没有的文件，各算一条。"""
    counts, hits = {}, {}
    for path, raw in sorted(_scoped(rule).items()):
        _comments, stripped = _swift.scan_source(raw)
        if "accessibility" in stripped:
            continue
        if not _declares_view(raw):
            continue
        key = "%s|zero-a11y" % path
        counts[key] = 1
        hits[key] = [(path, 0, "整个文件没有一处 .accessibility 修饰符")]
    return counts, hits


def _balanced_args(raw, open_at):
    """从 raw 的 open_at（一个左括号）取出配平的实参文本。"""
    depth = 0
    i = open_at
    n = len(raw)
    while i < n:
        if raw[i] == "(":
            depth += 1
        elif raw[i] == ")":
            depth -= 1
            if depth == 0:
                return raw[open_at + 1:i]
        i += 1
    return raw[open_at + 1:]


def _collect_cred_in_log(rule):
    """日志调用里出现凭证，或出现**未经脱敏**的 URL。

    怎么做到既不漏也不吵：
      · 调用点从**剥过注释与字符串**的源码上找（位置与原文一一对应，
        所以能按位置回到原文去看实参）；
      · 实参文本里出现凭证关键字（`token=` / `pin=` / `password=` …）→ 命中；
      · 实参文本里提到 URL（`url` / `URL`）→ 必须同时出现脱敏函数名
        （`redactedURL` / `redact(` / `shortURL(` / `maskedToken`）才算通过。
        仓库里 `RawLogStore` 已经走 `shortURL(url)`、`APIClient` 已经走 `redactedURL(url)`，
        所以现有代码是干净的 —— 这条门禁是**守住**这个干净，不是去修它。
    """
    counts, hits = {}, {}
    for path, raw in sorted(_scoped(rule).items()):
        _comments, stripped = _swift.scan_source(raw)
        for m in LOG_CALL.finditer(stripped):
            args = _balanced_args(raw, m.end() - 1)
            low = args.lower()
            if not any(k in low for k in CRED_MARKERS):
                if "url" not in low:
                    continue
                if any(s in low for s in SANITIZERS):
                    continue
            line = raw.count("\n", 0, m.start()) + 1
            key = "%s|凭证进日志" % path
            counts[key] = counts.get(key, 0) + 1
            hits.setdefault(key, []).append(
                (path, line, " ".join(args.split())[:110]))
    return counts, hits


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
            "CarKeeper/CarKeeper/AppStore.swift",
        ],
        "patterns": [
            (r"\[\s*String\s*:\s*Any\s*\??\s*\]", "[String: Any]"),
        ],
        "why": (
            "`[String: Any]` 是把编译期能查出来的问题推到运行期：键写错、类型变了、"
            "字段改名，都不报错，只在某个用户走到那一条分支时才崩。"
            "字典只允许出现在两个地方 —— Data 层的解码容器，与调试页的原始转储。"
            "这两处之外每多一处，边界就薄一分。\n"
            "2026-12-15（ADR-0012）把 `AppStore.swift` 纳入范围：它是 State 层的门面，"
            "而记分卡的 `typedict_total` 早就把它算进去了（179 处），"
            "门禁却只认 164 处 —— **同一份债，两套数字**，"
            "于是「在 AppStore 里新增一个字典」这条最容易被写下的路，居然是通的。"
        ),
    },
    "nocomments": {
        "title": "不许再往 Swift 源码里写解释性注释",
        "scopes": [
            "CarKeeper/CarKeeper/",
            "CarKeeper/Tests/",
            "Packages/",
        ],
        "patterns": [],
        "why": (
            "本项目的约定写在 `docs/archive/REFACTOR_PLAN_2026-12-02.md` §1.6：**不写代码注释**，"
            "设计决策写 `docs/ADR/`，代码靠命名与类型自解释。\n"
            "理由不是「注释没用」，而是注释有一个别的文档都没有的坏处：**它会过期**。"
            "注释说「这里是错的」，代码改成对的时候，注释还在 —— 于是读代码的人"
            "先读到一句假话，再自己验证一遍。一句话的成本是一行，代价是每个读者都得多做一遍。\n"
            "仓库里现存的注释是**历史债**，不是范式：它们记录的是一次次重构当时的想法，"
            "而那些想法有的已经改掉了。这条门禁只做一件事：**不许再增加**。"
            "清历史债是另一批专门的活（要把内容搬进 ADR 再删），不在这里顺手做 —— "
            "删注释不改变任何行为，却会让 diff 大到看不出真正改了什么。\n"
            "2026-12-15（ADR-0012）把 `Packages/` 纳入范围：Swift Package 是新代码，"
            "而新代码不该从第一天起就欠着注释债 —— "
            "实测 `Packages/CarKeeperCore/Tests/CorePureTests.swift` 当前 0 条注释，"
            "纳入即绿，不迁移基线。"
        ),
    },
    "zeroa11y": {
        "title": "Feature 文件不许一个可访问性修饰符都没有",
        "scopes": [
            "CarKeeper/CarKeeper/Features/",
        ],
        "patterns": [],
        "why": (
            "「零可访问性修饰符的 Feature 文件」是记分卡里权重最高的可访问性指标之一。\n"
            "为什么要卡「一个都没有」而不是「覆盖率」：覆盖率需要一个分母，"
            "而分母会被「多写几个修饰符」轻易做上去；「一个都没有」是**下限**——"
            "它只要求每个功能页至少有一处替 VoiceOver 用户说话的地方，"
            "剩下的靠逐页补强。\n"
            "现状是 18 个 Feature 文件一个都没有（它们多半是纯展示的 section 或卡片，"
            "但也可能是真的忘了）。这条门禁只保证**不再增加**，"
            "补齐是另一批活（补的是真实的标签与播报，不是凑数）。"
        ),
    },
    "nocredinlog": {
        "title": "日志里不许出现凭证或未经脱敏的 URL",
        "scopes": [
            "CarKeeper/CarKeeper/",
        ],
        "patterns": [],
        "why": (
            "审计 §3.4 指出：token 现在是**进 URL 的**（`Services/API.swift` 里 "
            "`url += \"&token=\\(TokenStore.currentToken())\"`），"
            "而 URL 正是最容易被原样打进日志的东西 —— 一次 `NSLog(\"REQ \\(url)\")` "
            "就把长期有效的凭证写进了设备日志（其它 App 读不到，但系统崩溃报告、"
            "用户自己导出日志、备份都会带走它）。\n"
            "仓库里已经有脱敏工具（`APIClient.redactedURL`、`RawLogStore.redact`），"
            "这条门禁的作用是**不许绕过它们**：任何日志调用只要提到了 URL 或凭证，"
            "就必须经过脱敏函数。"
        ),
    },
    "nonslog": {
        "title": "NSLog 不许再增加（往 os.Logger 收）",
        "scopes": [
            "CarKeeper/CarKeeper/",
        ],
        "patterns": [
            (r"\bNSLog\s*\(", "NSLog"),
        ],
        "why": (
            "记分卡里的 `os_logger` 指标（用 os.Logger 的文件数，目标 ≥1）现在是 0。\n"
            "NSLog 的问题不在于「会打日志」，而在于**它打不进系统日志索引**："
            "真机上的日志要靠 Xcode 连线才看得到，出问题时没人连着线，"
            "于是这些日志等于没写。os.Logger 走的是系统日志，"
            "崩溃报告与 Console 里都能捞到。\n"
            "但换 os.Logger 不是改一行 import 的事 —— 它要带上 subsystem/category，"
            "还要决定哪些内容属于隐私（`privacy` 标记）能不落盘。"
            "所以这一条先只做**止血**：不许再增加 NSLog，剩下的逐个换。"
        ),
    },
}

CUSTOM = {
    "nocomments": _collect_comments,
    "zeroa11y": _collect_zero_a11y,
    "nocredinlog": _collect_cred_in_log,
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
    if rule_name in CUSTOM:
        return CUSTOM[rule_name](rule)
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
        "nocomments": "enum __RatchetProbe {\n    static let f = 1\n}\n// 探针：一条解释性注释\n",
        "zeroa11y": "import SwiftUI\n\nstruct __RatchetProbe: View {\n    var body: some View { EmptyView() }\n}\n",
        "nocredinlog": "enum __RatchetProbe {\n    static func f() { NSLog(\"token=\\(x)\") }\n}\n",
        "nonslog": "enum __RatchetProbe {\n    static func f() { NSLog(\"x\") }\n}\n",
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
