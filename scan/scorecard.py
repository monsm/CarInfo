#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
scorecard.py —— 八维度记分卡：把「全维度更好」变成 CI 会拦的判据

为什么需要它（三轮审计共同缺的那一块）：

  2026-12-02 的审计立了一张八维度记分卡（架构分层 / 状态管理 / 数据层与网络 /
  UI 与设计一致性 / 性能 / 可访问性 / 测试与 CI / 工程化配置），
  2026-12-04 又记了一轮：总分 4.4 → 5.2。
  两份文档都写着同一句结论 —— **涨的那 0.8 分几乎全在局部修补上，
  架构分层与状态管理两栏原地不动。**

  但记分卡只活在文档里。文档不会拦人，所以：
    · 24 个提交里 `[String: Any]` 涨了 4 处 —— 记分卡没说什么；
    · `UserDefaults` 在 Features 里从 6 涨到 16 —— 记分卡没说什么；
    · 五轮审计反复写「必须先上棘轮」—— 记分卡没说什么。

  本文件就是那份记分卡的**可执行版本**。它做三件事：
    ① 把八个维度的当前状态量成**客观、可复算**的数（不是印象分）；
    ② 按公开的阈值把每个维度折成 0–10 分；
    ③ **任何一维掉分、任何一个指标退步，CI 立刻红**。

  为什么要有「只涨不跌」这条硬约束：
  「让全维度更好」这句话如果没有一个只允许向上的判据，它就只是一句愿望 ——
  而愿望在 24 个提交里的存活时间大约是零。
  棘轮只能往一个方向转：修掉一处 → 分数上去；写坏一处 → 分数下去，CI 红。
  这条约束比任何一条单独的规则都值钱，因为它让「变好」这件事**无法被悄悄撤销**。

  分数怎么来的（公开公式，不靠感觉）：
    每个指标先折成 0–10 的小分：
      · 「越少越好」的指标：sub = 10 × max(0, 1 − 实测 / T)，T 是「这一项满分崩掉」的值；
      · 「越多越好」的指标：sub = 10 × min(1, 实测 / T)，T 是「这一项满分」的值。
    维度分 = Σ(权重 × 小分) / Σ权重。
    每个指标的 T 与权重都写在下面，附理由 —— 分数是可争议的，公式必须是公开的。

  基线在 `scan/ratchet.json` 的 `scorecard` 段：
    · 维度分**只许升**（降了就是红）；
    · 指标值**只许朝更好的方向走**（退步了就是红，哪怕加权后总分没掉）。
    `--update` 只接受「变好」的更新：任何一项退步，它都会拒绝写入并报出来。

退出码：0 = 八维都没退步；1 = 有维度掉分或有指标退步。

用法：
    python scan/scorecard.py              # 门禁本体（退步 = 红）
    python scan/scorecard.py --report     # 只打印记分卡，不判
    python scan/scorecard.py --update     # 只在变好时把新分数写进基线
"""

import ast
import hashlib
import inspect
import io
import json
import os
import re
import subprocess
import sys
import textwrap

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASELINE = os.path.join(ROOT, "scan", "ratchet.json")
SPEC = os.path.join(ROOT, "CarKeeper", "project.yml")
WORKFLOW = os.path.join(ROOT, ".github", "workflows", "ios-build.yml")
TEST_FILE = os.path.join(ROOT, "CarKeeper", "Tests", "PureLogicTests.swift")

APP = os.path.join("CarKeeper", "CarKeeper")
FEATURES = "CarKeeper/CarKeeper/Features/"
STORES = "CarKeeper/CarKeeper/Stores/"
MODELS = "CarKeeper/CarKeeper/Models/"
DESIGN = "CarKeeper/CarKeeper/Design/"

DIMENSIONS = [
    "架构分层", "状态管理", "数据层与网络", "UI 与设计一致性",
    "性能", "可访问性", "测试与 CI", "工程化配置",
]


# --------------------------------------------------------------------------
# 取数：每个函数返回当前实况的整数（或布尔计成 0/1）
# --------------------------------------------------------------------------

def _walk(*roots):
    out = {}
    for r in roots:
        base = os.path.join(ROOT, r)
        if not os.path.isdir(base):
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = [d for d in dirnames if d not in ("Resources", "DerivedData")]
            for fn in filenames:
                if fn.endswith(".swift"):
                    p = os.path.join(dirpath, fn)
                    out[os.path.relpath(p, ROOT).replace(os.sep, "/")] = io.open(
                        p, encoding="utf-8", errors="replace").read()
    return out


def strip_noise(src):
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


class Ctx(object):
    def __init__(self):
        self.files = _walk(APP, "CarKeeper/Tests")
        self.code = {k: strip_noise(v) for k, v in self.files.items()}
        self.raw = self.files
        self.spec = io.open(SPEC, encoding="utf-8").read() if os.path.isfile(SPEC) else ""
        self.wf = io.open(WORKFLOW, encoding="utf-8").read() if os.path.isfile(WORKFLOW) else ""

    def in_scope(self, prefix):
        return {k: v for k, v in self.code.items() if k.startswith(prefix)}

    def scope_hits(self, prefix, rx):
        r = re.compile(rx)
        return sum(len(r.findall(v)) for v in self.in_scope(prefix).values())

    def scope_files_hit(self, prefix, rx):
        r = re.compile(rx)
        return sum(1 for v in self.in_scope(prefix).values() if r.search(v))

    def scope_lines(self, prefix, rx):
        r = re.compile(rx)
        return sum(len([l for l in v.split("\n") if r.search(l)]) for v in self.in_scope(prefix).values())

    def git_tracked(self, path):
        try:
            out = subprocess.run(["git", "ls-files", path], cwd=ROOT,
                                 stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        except OSError:
            return 0
        return len([l for l in out.stdout.decode("utf-8", "replace").split("\n") if l.strip()])


def strip_yaml_comments(text):
    out = []
    for line in text.split("\n"):
        quote = None
        cut = len(line)
        for i, ch in enumerate(line):
            if quote:
                if ch == quote:
                    quote = None
            elif ch in ('"', "'"):
                quote = ch
            elif ch == "#":
                cut = i
                break
        out.append(line[:cut])
    return "\n".join(out)


def _code_only(paths):
    """去掉整行注释后的源码（字符串保留 —— 凭证就在字符串里）。"""
    out = []
    for k, v in paths:
        out.append((k, "\n".join(l for l in v.split("\n") if not l.strip().startswith("//"))))
    return out


def m_source_roots(c):
    """project.yml 里 App target 声明了几个源码根。

    现在是三个（`CarKeeper/` + `Design` + `Services`）—— 同一套代码被切成三棵树，
    于是「这个文件在哪」与「谁编译它」要靠两处声明对齐才能回答。
    目标：1。
    """
    paths = re.findall(r"^\s*-\s+path:\s*(\S+)\s*$", c.spec, re.M)
    srcs = [p for p in paths if p in ("CarKeeper/", "Design", "Services", "Models", "App")]
    return len(srcs)


def m_features_appstore(c):
    return c.scope_hits(FEATURES, r"\bAppStore\s*\.\s*shared\b")


def m_features_apiclient(c):
    return c.scope_hits(FEATURES, r"\bAPIClient\b")


def m_features_userdefaults(c):
    return c.scope_hits(FEATURES, r"\bUserDefaults\b")


def m_models_coordinator(c):
    """Models 层反向依赖 coordinator（AppStore）的引用数。

    这是审计 §4.2 点名的反常：Models 是内层，却要读外层拼出来的字典，
    于是「Models 只依赖 Foundation」这条规则事实上不成立。
    """
    return c.scope_hits(MODELS, r"\bAppStore\b")


def m_singletons(c):
    """Features / Stores 里的全局单例（与 nosingleton 门禁同一口径）。"""
    return (c.scope_hits(FEATURES, r"\bstatic\s+(?:let|var)\s+shared\b")
            + c.scope_hits(STORES, r"\bstatic\s+(?:let|var)\s+shared\b"))


def m_observableobject(c):
    """`ObservableObject` 类型声明数 —— 两套观察机制并存的证据。"""
    r = re.compile(r":\s*ObservableObject\b")
    return len(r.findall("\n".join(c.code.values())))


def m_observedobject(c):
    """`@ObservedObject` 的使用点数。"""
    r = re.compile(r"(?<![\w])@ObservedObject\b")
    return len(r.findall("\n".join(c.code.values())))


def m_caches_uses(c):
    """`AppStore.caches` 这条平行状态通道的使用点。"""
    return len(re.findall(r"\.caches\b", "\n".join(c.code.values())))


def m_command_paths(c):
    """直连 `APIClient.sendControlCommand` 的处数 —— 审计 §3.5 的「三条路径」。

    现在是三处：`CommandCenter`（轮询到终态）、`ControlStore`（受理即成功）、
    `SiriShortcuts`（直连）。它们对「成功」的定义各不相同，
    于是同一件事在三个地方有不同的口径。目标：1。
    """
    r = re.compile(r"APIClient\s*\.\s*shared\s*\.\s*sendControlCommand")
    return len(r.findall("\n".join(c.code.values())))


def m_command_callsites(c):
    """控车指令的调用点总数（含经过 Store 的那些）。"""
    r = re.compile(r"\.sendControlCommand\(")
    return len(r.findall("\n".join(c.code.values())))


def m_store_files(c):
    return sum(1 for k in c.files if k.startswith(STORES))


def m_typedict_total(c):
    """App 四层业务代码里的 `[String: Any]` 总数（测试文件不算 —— 那是另一笔账）。"""
    r = re.compile(r"\[\s*String\s*:\s*Any\s*\??\s*\]")
    n = 0
    for k, v in c.code.items():
        if k.startswith("CarKeeper/Tests/"):
            continue
        n += len(r.findall(v))
    return n


def m_credentials_in_url(c):
    """凭证进 URL 的地方（token / pin 走 query）。

    审计 §3.4：这不是「要不要改」的问题，是「能不能验证」的问题 ——
    服务端是否接受 header token / body PIN，需要一次真机抓包才能确认。
    在那之前，这个数只能被记着，不能被假装解决。

    这一条查的是**字符串字面量**（`URLQueryItem(name: "token", …)`），
    所以必须用没被抹掉字符串的原文来查；注释行先剔掉。
    """
    r = re.compile(r"URLQueryItem\(\s*name:\s*\"(?:token|pin)\"|\[\s*\"(?:token|pin)\"\s*:")
    n = 0
    for _k, body in _code_only(c.raw.items()):
        n += len(r.findall(body))
    return n


def m_nslog(c):
    return len(re.findall(r"\bNSLog\b", "\n".join(c.code.values())))


def m_os_logger(c):
    """用 `os.Logger` 的文件数 —— 结构化日志的落地程度。"""
    return sum(1 for v in c.code.values() if re.search(r"\bos\s*\.\s*Logger\b", v))


def m_envelope_fail_closed(c):
    """响应信封「默认失败关闭」是否在位（审计 §1.1 列为已修）。"""
    api = c.code.get("CarKeeper/CarKeeper/Services/API.swift", "")
    return 1 if re.search(r"ok\s*=\s*false", api) else 0


def m_font_literals(c):
    """写死的字号字面量（`.system(size: <数字>`）—— 设计令牌被绕开的次数。

    2026-12-15 口径修正（ADR-0011）：旧口径的 scope 是 `FEATURES + DESIGN`，
    两个字符串拼出来是 `CarKeeper/CarKeeper/Features/CarKeeper/CarKeeper/Design/`
    —— 一个不存在的路径，于是这个指标恒为 0、恒拿满分（3.0 分权重挂在空指针上）。
    新口径拆成 Features 与 Design 两段分别统计，并且**要求数字字面量**：
    `.system(size: TokensSize.icon)` 是令牌引用，不是字面量。
    令牌定义处 `Design/Tokens.swift` 按 `scan/design.py` 的既有口径豁免。
    """
    r = re.compile(r"\.system\(size:\s*\d")
    n = c.scope_hits(FEATURES, r.pattern) + c.scope_hits(DESIGN, r.pattern)
    tok = c.code.get("CarKeeper/CarKeeper/Design/Tokens.swift", "")
    n -= len(r.findall(tok))
    return n


def m_color_literals(c):
    """写死的颜色字面量（`Color(red:` / `Color(hex` / `#RRGGBB`）。

    2026-12-15 口径修正（ADR-0011）：同 `m_font_literals` —— 旧 scope 是
    不存在的拼接路径，指标恒为满分。令牌定义处 `Design/Tokens.swift` 豁免。
    """
    r = re.compile(r"Color\(\s*(red|white)\s*:|Color\(\s*hex|#[0-9A-Fa-f]{6}\b")
    n = c.scope_hits(FEATURES, r.pattern) + c.scope_hits(DESIGN, r.pattern)
    tok = c.code.get("CarKeeper/CarKeeper/Design/Tokens.swift", "")
    n -= len(r.findall(tok))
    return n


def _inline_cn_per_file(c):
    """Features 层每个文件里的中文字面量（已剔除注释行与 a11y 调用上的字符串）。

    2026-12-15（ADR-0011）：a11y 调用上的字符串**整个调用**都不计数，
    不只是调用所在的那一行 —— `.accessibilityLabel(` 跨行写时（TyreCard.swift:92、
    MapSpineReadouts.swift:106），续行里的文案以前会被当成「内联用户可见文案」
    记进来。现在按括号深度跟踪到调用结束为止。
    """
    r = re.compile(r'"[^"]*[一-鿿][^"]*"')
    a11y_markers = (".accessibilityLabel(", ".accessibilityValue(", ".accessibilityHint(")
    out = {}
    for k, v in c.raw.items():
        if not k.startswith(FEATURES):
            continue
        kept = []
        depth = 0
        skipping = False
        for line in v.split("\n"):
            if line.strip().startswith("//"):
                continue
            stripped = re.sub(r'"[^"]*"', '""', line)
            if skipping:
                depth += stripped.count("(") - stripped.count(")")
                if depth <= 0:
                    skipping = False
                kept.append(stripped)
                continue
            if any(m in stripped for m in a11y_markers):
                depth += stripped.count("(") - stripped.count(")")
                skipping = depth > 0
                kept.append(stripped)
                continue
            kept.append(line)
        out[k] = r.findall("\n".join(kept))
    return out


def m_inline_cn(c):
    """Features 层里**跨文件重复**的中文字符串超额份数。

    2026-12-15 口径修正（ADR-0011）：旧口径数的是「中文字面量总数」，
    而 ADR-0008 已经决定「本地化：承认不做」—— 于是**只出现一次的文案不是债**
    （它既不会被复用，也不会被翻译）。真正有维护成本的是「同一句话散落在
    多个文件里，改一处漏一处」。

    新口径：对每个出现在 2 个以上文件里的字符串，
    超额 = 出现次数 − 出现文件数。单文件内的重复不计（那是局部代码问题）。
    实测：1130 条中文字面量里 868 条互不相同，87 条跨文件，
    超额合计 57。

    保留 ADR-0010 已确立的「a11y 调用行上的字符串不计数」。

    阈值随之重定：T 从 1500 改为 76。中性对照 = 旧口径下的 sub 分
    （1130/1500 → 2.4667）在新口径下对应的 T = 57 × 1500 / 1130 ≈ 75.7，
    取 76。于是「口径变了但分数不变」这件事是**算得出来的**，
    而不是靠感觉 —— 详见 ADR-0011 §决策第 8 条。
    """
    per_file = _inline_cn_per_file(c)
    occ = {}
    files_of = {}
    for path, literals in per_file.items():
        for s in literals:
            occ[s] = occ.get(s, 0) + 1
            files_of.setdefault(s, set()).add(path)
    n = 0
    for s, count in occ.items():
        fs = len(files_of[s])
        if fs > 1:
            n += count - fs
    return n


def m_ds_files(c):
    return sum(1 for k in c.files if k.startswith(DESIGN))


def m_max_sleep_ms(c):
    """启动路径上最长的硬 sleep（毫秒）。Splash 的 1.5 秒在这里。

    2026-12-14 口径校准（ADR-0010）：旧口径扫**全仓**的 Task.sleep，
    于是 `LoginView` 的 1 秒与 `RefreshLoop` 的 1 秒（都不在启动路径上）
    也会被算进来 —— 指标写着「启动路径」，量的却是「全仓最长的 sleep」。
    新口径只扫启动路径上的文件（App 入口 + Splash 视图）。
    """
    startup = [v for k, v in c.code.items()
               if k.endswith("CarKeeperApp.swift") or k.endswith("Features/SplashView.swift")]
    ms = [int(x.replace("_", "")) / 1e6 for x in re.findall(
        r"Task\.sleep\(nanoseconds:\s*([0-9_]+)\)", "\n".join(startup))]
    return int(max(ms)) if ms else 0


def m_fixed_heights(c):
    """写死的固定高度（`.frame(height:`）—— 动态字体与横竖屏下的裁切风险。"""
    return c.scope_hits(FEATURES, r"\.frame\(\s*height\s*:")


def m_perf_markers(c):
    """已落地的性能手段数量（LTTB 降采样、pageDeck 按需建页、后台持久化、
    壁纸下采样、ciPick 快路径、LazyVStack、图表抽稀……）。"""
    markers = [
        (r"LTTB|lttb", "图表降采样"),
        (r"pageDeck", "地图按需建页"),
        (r"historyQueue|persistQueue|backgroundWrite|writeQueue|saveQueue", "历史后台持久化"),
        (r"downsample|Downsample", "壁纸下采样"),
        (r"LazyVStack", "惰性列表"),
        (r"ciPick", "ciPick 快路径"),
    ]
    joined = "\n".join(c.code.values())
    return sum(1 for rx, _ in markers if re.search(rx, joined))


def m_refresh_files(c):
    return sum(1 for v in c.code.values() if "RefreshLoop" in v)


VIEW_DECL = re.compile(
    r"(?m)^\s*(?:public\s+|internal\s+|private\s+|fileprivate\s+|final\s+)*"
    r"(?:struct|class|enum)\s+\w+[^\n{]*:\s*(?:SwiftUI\.)?View\b")


def m_zero_a11y_files(c):
    """声明了 SwiftUI 视图、却一个可访问性修饰符都没有的 Feature 文件数。

    2026-12-14 口径校准（ADR-0010 第 7 条）：旧口径数的是「Features 下没有
    accessibility 字样的文件」，里面混着 9 个不是视图的文件（CommandCenter、
    MapSpineData、SiriShortcuts …）—— 它们本来就没有落点，加修饰符是凑数。
    新口径只数**声明了视图类型**的文件。
    """
    r = re.compile(r"\.accessibility|accessibilityLabel|accessibilityValue|"
                   r"accessibilityHint|accessibilityAddTraits|accessibilityIdentifier")
    n = 0
    for k, v in c.raw.items():
        if not k.startswith(FEATURES):
            continue
        if r.search(v):
            continue
        if not VIEW_DECL.search(v):
            continue
        n += 1
    return n


def m_a11y_uses(c):
    """可访问性修饰符的**有用**用法数（替 VoiceOver 用户说话的那些）。

    2026-12-15 口径修正（ADR-0011）：旧口径匹配 `\\.accessibility\\w*`，
    于是 `.accessibilityHidden(true)`（**让 VoiceOver 读不到这个元素**）
    与 `.accessibilityLabel` 同等计分 —— 藏元素涨分、补标签也涨分。
    新口径排除 `accessibilityHidden`。
    `.accessibilityElement` **保留**：它的 `children: .combine` / `.contain` /
    `.ignore` 都给 VoiceOver 真实的结构信息（实测：combine 27、contain 16、
    ignore 9、裸调用 5）。
    实测：207 → 190。
    """
    r = re.compile(r"\.accessibility(?!Hidden)\w*")
    return len(r.findall("\n".join(c.code.values())))


def m_contrast_helper(c):
    """对比度助手是否在位（`onColor`：保证状态色文字 ≥ 4.5:1）。"""
    return sum(1 for v in c.code.values() if "onColor" in v)


def m_a11y_adr(c):
    """可访问性取舍是否写进了 ADR（`scaledSize` 的 1.3× 上限必须留痕）。

    2026-12-14 口径校准（ADR-0010）：只认可**明确写了 `scaledSize`** 的 ADR。
    旧口径是「文本里出现 可访问性 / a11y / scaledSize 任一就算」——
    那样 ADR-0003 与 ADR-0008 只是顺带提词就被计成 2 分，
    而真正该记录的 scaledSize 取舍反而没人写。
    """
    adr = os.path.join(ROOT, "docs", "ADR")
    if not os.path.isdir(adr):
        return 0
    n = 0
    for fn in os.listdir(adr):
        if fn.endswith(".md"):
            t = io.open(os.path.join(adr, fn), encoding="utf-8", errors="replace").read()
            if "scaledSize" in t:
                n += 1
    return n


def m_test_count(c):
    """单元测试用例数：App 的 Tests/ 与将来 Swift Package 里的 Tests/ 并集（按函数名去重）。

    2026-12-14 口径校准（ADR-0010）：旧口径只读 PureLogicTests.swift 一个文件，
    测试搬进 Package 之后就会从记分卡上消失。
    """
    names = set()
    bases = [os.path.join(ROOT, "CarKeeper", "Tests"),
             os.path.join(ROOT, "Packages")]
    for base in bases:
        if not os.path.isdir(base):
            continue
        for dirpath, _dirnames, filenames in os.walk(base):
            for fn in filenames:
                if not fn.endswith(".swift"):
                    continue
                if dirpath.startswith(os.path.join(ROOT, "Packages")):
                    parts = dirpath.replace("\\", "/").split("/")
                    if "Tests" not in parts:
                        continue
                t = io.open(os.path.join(dirpath, fn), encoding="utf-8", errors="replace").read()
                names.update(re.findall(r"func\s+(test\w+)", t))
    return len(names)


def _test_func_bodies():
    """两棵测试树里的所有 test 函数：[(相对路径, 函数名, 函数源码)]。

    范围：`CarKeeper/Tests/` 与 `Packages/**/Tests/**`（与 `m_test_count` 同源）。
    """
    out = []
    for base in (os.path.join(ROOT, "CarKeeper", "Tests"), os.path.join(ROOT, "Packages")):
        if not os.path.isdir(base):
            continue
        for dirpath, _dn, filenames in os.walk(base):
            if base.endswith("Packages"):
                parts = dirpath.replace("\\", "/").split("/")
                if "Tests" not in parts:
                    continue
            for fn in sorted(filenames):
                if not fn.endswith(".swift"):
                    continue
                p = os.path.join(dirpath, fn)
                rel = os.path.relpath(p, ROOT).replace(os.sep, "/")
                src = io.open(p, encoding="utf-8", errors="replace").read()
                marks = [(m.start(), m.group(1)) for m in re.finditer(
                    r"(?m)^\s*func\s+(test\w*)\s*\(\s*\)", src)]
                for i, (pos, name) in enumerate(marks):
                    end = marks[i + 1][0] if i + 1 < len(marks) else len(src)
                    out.append((rel, name, src[pos:end]))
    return out


STORE_NETWORK_TYPES = (
    "AppStore", "VehicleStore", "ChargeStore", "ControlStore", "LocationStore",
    "TripStore", "HealthStore", "APIClient", "APIError", "APIConfig",
    "APIStatistic", "CommandService", "CommandOutcome", "CommandCenter",
    "CommandHistoryTracker", "ControlPendingStore", "CommandRecord",
    "TokenStore", "PinStore", "TokenConfig", "CAControlStatus", "CACar",
    "CAChargeInfo", "CAUserInfo", "CACheckResult",
)


def m_store_network_tests(c):
    """Store / 网络 / 命令状态机上的特征测试数 —— 审计 §4.1 的核心缺口。

    2026-12-15 口径修正（ADR-0011）：旧口径只读
    `CarKeeper/Tests/PureLogicTests.swift` 一个文件，而且按**函数名**匹配
    `Store|Token|Command|Cache|Logout|Switch|Timeout|Refresh` ——
    那是在数**名字**，不是在数**被测对象**：
    `testCommandCapabilityMapsToFunCodeKeys`（名字里有 Command）并不碰命令状态机，
    而 `testSuccessEnvelopeWins`（真在测响应信封）却因为名字里没关键词而不被计数。

    新口径：读**两棵**测试树，按测试函数源码里**引用了哪些类型**来判断 ——
    引用了 Store / APIClient / 命令 / 令牌 / DTO 之一的，算一个特征测试。
    实测：6 → 17（`PureLogicTests.swift` 15 + `CorePureTests.swift` 2）。
    """
    rx = re.compile(r"\b(%s)\b" % "|".join(STORE_NETWORK_TYPES))
    n = 0
    for _rel, _name, body in _test_func_bodies():
        if rx.search(body):
            n += 1
    return n


def m_tests_on_push(c):
    """CI 是否在 push 上真的跑测试（现在只有 schedule / 手动）。

    2026-12-14 口径校准（ADR-0010）：旧口径抓 `unit-tests` 这个 job 名的 if —
    改个 job 名就能绕过。新口径解析工作流里的每个 job：
    只要有一个 job **能在 push 上跑** 且真的执行测试命令（`xcodebuild test`
    或 `swift test`，不是 build-for-testing），就算 1。
    """
    wf = strip_yaml_comments(c.wf)
    if "jobs:" not in wf:
        return 0
    header, jobs_text = wf.split("jobs:", 1)
    if not re.search(r"(?m)^\s{2}push:\s*$", header):
        return 0
    blocks = re.split(r"(?m)^  ([A-Za-z0-9_-]+):\s*$", jobs_text)
    for i in range(1, len(blocks) - 1, 2):
        body = blocks[i + 1]
        if not re.search(r"(xcodebuild\s+test\b|swift\s+test\b)", body):
            continue
        m = re.search(r"(?m)^    if:\s*(.+)$", body)
        if m and "push" not in m.group(1):
            continue
        return 1
    return 0


def m_gate_count(c):
    wf = strip_yaml_comments(c.wf)
    m = re.search(r"for\s+s\s+in\s+([^;]+);", wf)
    n = len(m.group(1).split()) if m else 0
    return n + (1 if "check_style.js" in wf else 0)


def m_ci_timeout(c):
    """CI job 的超时上限（分钟）—— 额度是 10 倍计费的，越短越省。"""
    vals = [int(x) for x in re.findall(r"timeout-minutes:\s*(\d+)", c.wf)]
    return max(vals) if vals else 0


def m_docs_tracked(c):
    """docs/ 是否进了版本控制（审计 §4.6：审计文档本身会丢）。"""
    return 1 if c.git_tracked("docs") else 0


def m_swiftlint_in_ci(c):
    """SwiftLint 在 CI 里是不是**零容忍硬墙**（ADR-0014）。

    原判据是「工作流里出现过 `swiftlint lint` 这几个字」——
    一句注释就能满足它，而那时 CI 里根本没有 swiftlint（所以它一直是 0）。
    现在要求三件事同时成立：
      ① 工作流里装了**钉死版本**（带 sha256 校验）的 swiftlint；
      ② 门禁 `scan/swiftlintgate.py` 真的进了 CI 的清单；
      ③ 违规基线是空的 —— 一条都不许有。
    ③ 是关键：基线非空时那只是「不再新增」的记账，不是硬墙。
    这是**收紧**不是放水：口径变严，分数更难拿，所以这一轮它仍然是 0。
    """
    wf = strip_yaml_comments(c.wf)
    if "swiftlintgate" not in wf:
        return 0
    if "SWIFTLINT_VERSION" not in wf or "SWIFTLINT_SHA256" not in wf:
        return 0
    path = os.path.join(ROOT, "scan", "swiftlint_baseline.json")
    if not os.path.isfile(path):
        return 0
    try:
        with io.open(path, encoding="utf-8") as f:
            data = json.load(f)
    except Exception:
        return 0
    return 0 if (data.get("counts") or {}) else 1


def m_plist_drift(c):
    return 1 if "plistdrift" in c.wf else 0


def m_privacy_manifest(c):
    p = os.path.join(ROOT, "CarKeeper", "CarKeeper", "Resources", "PrivacyInfo.xcprivacy")
    return 1 if os.path.isfile(p) else 0


def m_adr_count(c):
    adr = os.path.join(ROOT, "docs", "ADR")
    if not os.path.isdir(adr):
        return 0
    return len([f for f in os.listdir(adr) if f.endswith(".md")])


METRICS = [
    # id, 维度, 说明, 方向, T, 权重, 取数
    ("source_roots", "架构分层", "App target 的源码根数量", "down", 5, 1.5, m_source_roots),
    ("features_appstore", "架构分层", "Features 直连 AppStore.shared", "down", 60, 1.5, m_features_appstore),
    ("features_apiclient", "架构分层", "Features 引用 APIClient", "down", 40, 1.0, m_features_apiclient),
    ("features_userdefaults", "架构分层", "Features 引用 UserDefaults", "down", 25, 1.0, m_features_userdefaults),
    ("models_coordinator", "架构分层", "Models 反向引用 coordinator", "down", 25, 1.0, m_models_coordinator),

    ("singletons_feats_stores", "状态管理", "Features/Stores 的全局单例", "down", 10, 2.0, m_singletons),
    ("observableobject", "状态管理", "ObservableObject 类型数（两套观察机制）", "down", 15, 1.0, m_observableobject),
    ("observedobject", "状态管理", "@ObservedObject 使用点", "down", 30, 1.0, m_observedobject),
    ("caches_uses", "状态管理", "AppStore.caches 平行状态通道", "down", 60, 1.0, m_caches_uses),
    ("command_paths", "状态管理", "直连 APIClient 的控车路径数", "down", 6, 1.5, m_command_paths),
    ("command_callsites", "状态管理", "控车指令调用点总数", "down", 8, 0.5, m_command_callsites),
    ("store_files", "状态管理", "Stores 层文件数（已拆出的子 Store）", "up", 6, 0.5, m_store_files),

    ("typedict_total", "数据层与网络", "[String: Any] 总数", "down", 250, 2.0, m_typedict_total),
    ("credentials_in_url", "数据层与网络", "凭证进 URL 的处数", "down", 4, 1.5, m_credentials_in_url),
    ("nslog", "数据层与网络", "NSLog 调用数", "down", 15, 1.0, m_nslog),
    ("os_logger", "数据层与网络", "用 os.Logger 的文件数", "up", 1, 1.0, m_os_logger),
    ("envelope_fail_closed", "数据层与网络", "响应信封默认失败关闭", "up", 1, 1.0, m_envelope_fail_closed),

    ("font_literals", "UI 与设计一致性", "写死的字号字面量", "down", 30, 1.5, m_font_literals),
    ("color_literals", "UI 与设计一致性", "写死的颜色字面量", "down", 30, 1.5, m_color_literals),
    ("inline_cn", "UI 与设计一致性", "Features 内联中文字符串", "down", 76, 1.0, m_inline_cn),
    ("ds_files", "UI 与设计一致性", "设计系统组件文件数", "up", 15, 0.5, m_ds_files),

    ("max_sleep_ms", "性能", "启动路径最长硬 sleep（毫秒）", "down", 2000, 2.0, m_max_sleep_ms),
    ("fixed_heights", "性能", "写死的固定高度", "down", 80, 1.0, m_fixed_heights),
    ("perf_markers", "性能", "已落地的性能手段数", "up", 6, 1.0, m_perf_markers),
    ("refresh_files", "性能", "用到 RefreshLoop 的文件数", "up", 1, 0.5, m_refresh_files),

    ("zero_a11y_files", "可访问性", "零可访问性修饰符的 Feature 文件", "down", 50, 2.0, m_zero_a11y_files),
    ("a11y_uses", "可访问性", "可访问性修饰符使用数", "up", 400, 1.0, m_a11y_uses),
    ("contrast_helper", "可访问性", "对比度助手在位", "up", 1, 1.0, m_contrast_helper),
    ("a11y_adr", "可访问性", "可访问性取舍写进 ADR", "up", 1, 0.5, m_a11y_adr),

    ("test_count", "测试与 CI", "单元测试用例数", "up", 200, 2.0, m_test_count),
    ("store_network_tests", "测试与 CI", "Store/网络/命令的特征测试数", "up", 20, 1.5, m_store_network_tests),
    ("tests_on_push", "测试与 CI", "push 上真的跑测试", "up", 1, 1.5, m_tests_on_push),
    ("gate_count", "测试与 CI", "CI 门禁条数", "up", 45, 1.0, m_gate_count),
    ("ci_timeout", "测试与 CI", "CI job 超时上限（分钟）", "down", 45, 0.5, m_ci_timeout),

    ("docs_tracked", "工程化配置", "docs/ 已纳入版本控制", "up", 1, 1.5, m_docs_tracked),
    ("swiftlint_in_ci", "工程化配置", "SwiftLint 在 CI 里跑且违规清零（零容忍硬墙）", "up", 1, 1.0, m_swiftlint_in_ci),
    ("plist_drift", "工程化配置", "Info.plist 漂移门禁在位", "up", 1, 1.0, m_plist_drift),
    ("privacy_manifest", "工程化配置", "隐私清单在位", "up", 1, 1.0, m_privacy_manifest),
    ("adr_count", "工程化配置", "ADR 条数", "up", 8, 1.0, m_adr_count),
]


# --------------------------------------------------------------------------
# 规格指纹（ADR-0011）：指标的定义必须进基线，改定义必须留下 ADR
# --------------------------------------------------------------------------

SPEC_VERSION = 1
ADR_DIR = os.path.join(ROOT, "docs", "ADR")


def metric_body_hash(fn):
    """取数函数**函数体**的 SHA-256（取 docstring 之外的部分）。

    为什么只哈希函数体：文件里别处的改动（加一个指标、改注释、调顺序）
    不该触发「定义变了」。而函数体变了就是定义变了 —— 那必须留下 ADR。
    """
    src = textwrap.dedent(inspect.getsource(fn))
    tree = ast.parse(src)
    node = tree.body[0]
    body = list(node.body)
    if body and isinstance(body[0], ast.Expr) and isinstance(body[0].value, ast.Constant) \
            and isinstance(body[0].value.value, str):
        body = body[1:]
    clone = ast.Module(body=body, type_ignores=[])
    ast.fix_missing_locations(clone)
    code = ast.unparse(clone)
    return hashlib.sha256(code.encode("utf-8")).hexdigest()[:16]


def current_spec():
    """当前每个指标的规格：{id: {direction, t, weight, fn}}"""
    out = {}
    for mid, _dim, _label, direction, t, w, fn in METRICS:
        out[mid] = {
            "direction": direction,
            "t": t,
            "weight": w,
            "fn": metric_body_hash(fn),
        }
    return out


def load_spec():
    """基线里存的规格段。"""
    if not os.path.isfile(BASELINE):
        return {}
    with io.open(BASELINE, encoding="utf-8") as f:
        data = json.load(f)
    return data.get("spec") or {}


def save_spec(spec, changes):
    with io.open(BASELINE, encoding="utf-8") as f:
        data = json.load(f)
    data["spec"] = spec
    data["spec_changes"] = changes
    with io.open(BASELINE, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=True)
        f.write("\n")


def load_spec_changes():
    if not os.path.isfile(BASELINE):
        return []
    with io.open(BASELINE, encoding="utf-8") as f:
        data = json.load(f)
    return data.get("spec_changes") or []


def adr_exists(name):
    return bool(name) and os.path.isfile(os.path.join(ADR_DIR, name))


def spec_problems(cur=None, base=None, changes=None):
    """规格与基线不一致时，返回问题清单（不打印）。

    判据：
      ① 某个指标的指纹 / 方向 / T / 权重变了，
         而 `spec_changes` 里没有一条覆盖这个指标的迁移记录 → 问题；
      ② 迁移记录里的 ADR 文件不存在 → 问题；
      ③ 基线里有、现在没有的指标（指标被删了） → 问题；
      ④ 现在有、基线里没有的指标（指标被新增了） → 问题。
    """
    cur = cur if cur is not None else current_spec()
    base = base if base is not None else load_spec()
    changes = changes if changes is not None else load_spec_changes()
    problems = []
    if not base:
        return ["基线里没有 spec 段 —— 指标规格不在被比较的范围内（ADR-0011）"]

    covered = {}
    for ch in changes:
        mid = ch.get("metric")
        if not mid:
            continue
        covered.setdefault(mid, []).append(ch)

    for mid in sorted(base):
        if mid not in cur:
            problems.append("指标 %s 从记分卡里消失了（基线里有，现在没有）" % mid)
            continue
        b = base[mid]
        c = cur[mid]
        diffs = []
        for key in ("direction", "t", "weight", "fn"):
            if b.get(key) != c.get(key):
                diffs.append("%s %s→%s" % (key, b.get(key), c.get(key)))
        if not diffs:
            continue
        recs = covered.get(mid) or []
        valid = [r for r in recs if adr_exists(r.get("adr"))]
        if not valid:
            problems.append(
                "指标 %s 的规格变了（%s），但没有一条引用了真实 ADR 的迁移记录"
                % (mid, "，".join(diffs)))
    for mid in sorted(cur):
        if mid not in base:
            problems.append("指标 %s 是新增的（基线里没有）—— 新增指标必须由 ADR 记下" % mid)
    for r in changes:
        name = r.get("adr")
        if not adr_exists(name):
            problems.append("迁移记录引用的 ADR %s 不存在（docs/ADR/ 下找不到）"
                            % (name or "(空)"))
    return problems


def sub_score(value, direction, t):
    if direction == "down":
        return 10.0 * max(0.0, 1.0 - float(value) / float(t))
    return 10.0 * min(1.0, float(value) / float(t))


def measure(c):
    """算出每个指标的当前值、每个维度的小分与总分"""
    values = {}
    subs = {}
    for mid, dim, _label, direction, t, w, fn in METRICS:
        values[mid] = fn(c)
        subs[mid] = sub_score(values[mid], direction, t)
    dims = {}
    for dim in DIMENSIONS:
        rows = [r for r in METRICS if r[1] == dim]
        wsum = sum(r[5] for r in rows)
        dims[dim] = round(sum(r[5] * subs[r[0]] for r in rows) / wsum, 2) if wsum else 0.0
    return values, subs, dims


def load_baseline():
    if not os.path.isfile(BASELINE):
        return {}
    with io.open(BASELINE, encoding="utf-8") as f:
        data = json.load(f)
    return data.get("scorecard", {})


def save_baseline(entry):
    with io.open(BASELINE, encoding="utf-8") as f:
        data = json.load(f)
    data["scorecard"] = entry
    with io.open(BASELINE, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=True)
        f.write("\n")


def metric_direction(mid):
    for r in METRICS:
        if r[0] == mid:
            return r[3]
    return "down"


def regressed(mid, old, new):
    d = metric_direction(mid)
    if d == "down":
        return new > old
    return new < old


def _probe_metrics():
    """写探针文件，返回 [(探针绝对路径, 探针相对路径, 探针源码)]。

    探针要同时触发本轮修正过的五个指标：

    · `typedict_total`：一个 `static let payload: [String: Any] = [:]`（+1）；
    · `inline_cn`：**同一句中文在两个文件里出现，其中一个文件里出现两次**
      —— 新口径的超额 = 出现次数 − 出现文件数，所以「每个文件各一次」不涨，
      必须有一个文件里多一次才算超额；
    · `font_literals` / `color_literals`：写死字号与颜色；
    · `a11y_uses`：加一个 accessibilityLabel；
    · `store_network_tests`：一个引用了 `AppStore` 的测试函数。
    """
    probes = []
    probes.append((
        "CarKeeper/CarKeeper/Features/__ScorecardProbe.swift",
        "import SwiftUI\n\n"
        "enum __ScorecardProbe {\n"
        "    static let payload: [String: Any] = [:]\n"
        "}\n\n"
        "struct __ScorecardProbeView: View {\n"
        "    var body: some View {\n"
        "        Text(\"探针文案\")\n"
        "            .font(.system(size: 13))\n"
        "            .foregroundColor(Color(red: 0.1, green: 0.2, blue: 0.3))\n"
        "            .accessibilityLabel(Text(\"探针\"))\n"
        "        Text(\"探针文案\")\n"
        "    }\n"
        "}\n",
    ))
    probes.append((
        "CarKeeper/CarKeeper/Features/__ScorecardProbe2.swift",
        "import SwiftUI\n\n"
        "struct __ScorecardProbe2: View {\n"
        "    var body: some View {\n"
        "        Text(\"探针文案\")\n"
        "    }\n"
        "}\n",
    ))
    probes.append((
        "CarKeeper/Tests/__ScorecardProbeTests.swift",
        "import XCTest\n\n"
        "final class __ScorecardProbeTests: XCTestCase {\n"
        "    func test__scorecard_probe_store_network() {\n"
        "        _ = AppStore.self\n"
        "    }\n"
        "}\n",
    ))
    return [(os.path.join(ROOT, rel), rel, src) for rel, src in probes]


def selftest():
    """反向自测：注入一处会让指标变差的写法，必须被记分卡判成「退步」。

    为什么记分卡也需要自测：
    它是唯一一条**靠「没有变差」来判定通过**的门禁 ——
    也就是说，如果「变差」这条判定逻辑本身写坏了（比如方向反了、
    指标取空了），它会一直绿，而绿得毫无意义。
    所以这里真的把树弄脏一次，看它会不会红。

    2026-12-15（ADR-0011）扩到三件事：
      ① 原有：注入探针后 `typedict_total` 必须变化；
      ② 本轮修正过的五个指标（`inline_cn` / `font_literals` /
         `color_literals` / `a11y_uses` / `store_network_tests`）
         每个都必须**证明它能变** —— 否则「换了个数字」与「换了口径」
         在输出上长得一样；
      ③ 规格指纹：篡改一个指标的指纹而不写迁移记录，必须报红。
    """
    probes = _probe_metrics()
    c = Ctx()
    base = load_baseline()
    base_metrics = base.get("metrics", {})

    values, _subs, _dims = measure(c)
    dirty = dict(values)
    dirty["typedict_total"] = values["typedict_total"] + 1

    written = []
    try:
        for path, _rel, src in probes:
            with io.open(path, "w", encoding="utf-8") as f:
                f.write(src)
            written.append(path)
        probe_values, _s, _d = measure(Ctx())
    finally:
        for path in written:
            if os.path.exists(path):
                os.remove(path)

    if probe_values["typedict_total"] != values["typedict_total"] + 1:
        print("❌ 反向自测失败：注入探针后指标没有变化 —— 这条指标根本没在量它该量的东西")
        return 1
    print("✅ 反向：注入探针后 typedict_total 从 %d 变成 %d，已被记为退步。"
          % (values["typedict_total"], probe_values["typedict_total"]))

    if regressed("typedict_total", values["typedict_total"], probe_values["typedict_total"]):
        print("✅ 退步判定方向正确（越少越好 → 变大即退步）。")
    else:
        print("❌ 退步判定方向反了 —— 记分卡会永远绿")
        return 1

    expected = {
        "inline_cn": (values["inline_cn"], probe_values["inline_cn"]),
        "font_literals": (values["font_literals"], probe_values["font_literals"]),
        "color_literals": (values["color_literals"], probe_values["color_literals"]),
        "a11y_uses": (values["a11y_uses"], probe_values["a11y_uses"]),
        "store_network_tests": (values["store_network_tests"], probe_values["store_network_tests"]),
    }
    for mid, (before, after) in sorted(expected.items()):
        if before == after:
            print("❌ 反向自测失败：%s 注入探针后没有变化 —— 这一条改过的指标量不到它该量的东西"
                  % mid)
            return 1
        print("✅ 反向：%s %s → %s（探针生效）" % (mid, before, after))

    if base_metrics:
        dirty_now = []
        for mid in sorted(base_metrics):
            old = base_metrics[mid]
            new = dirty.get(mid)
            if new is None:
                continue
            if regressed(mid, old, new):
                dirty_now.append(mid)
        if "typedict_total" not in dirty_now:
            print("❌ 注入的退步没被基线比较抓到")
            return 1
        print("✅ 基线比较抓到了这处退步（当前树是干净的，探针已删除）。")

    cur = current_spec()
    tampered = {}
    for mid in cur:
        tampered[mid] = dict(cur[mid])
    first = sorted(tampered)[0]
    tampered[first]["fn"] = "0000000000000000"
    if not spec_problems(cur=tampered, base=load_spec(), changes=[]):
        print("❌ 反向自测失败：篡改了指标 %s 的指纹却没被报出来 —— 规格指纹是死的" % first)
        return 1
    print("✅ 反向：篡改 %s 的指纹已被报出（规格指纹生效）。" % first)
    if spec_problems(cur=cur, base=load_spec(), changes=load_spec_changes()):
        print("❌ 反向自测失败：当前规格被自己的基线判成有问题")
        return 1
    print("✅ 当前规格与基线一致（无未登记的规格变更）。")
    return 0


def main(argv):
    report_only = "--report" in argv
    update = "--update" in argv
    seed = "--seed" in argv
    if "--selftest" in argv:
        return selftest()
    c = Ctx()
    values, subs, dims = measure(c)
    base = load_baseline()
    spec_issues = spec_problems()

    print("=" * 72)
    print("八维度记分卡")
    print("=" * 72)
    for dim in DIMENSIONS:
        rows = [r for r in METRICS if r[1] == dim]
        b = base.get("dimensions", {}).get(dim)
        mark = ""
        if b is not None:
            mark = "（基线 %.2f，%+.2f）" % (b, dims[dim] - b)
        print("")
        print("【%s】 %.2f / 10%s" % (dim, dims[dim], mark))
        for r in rows:
            mid, _d, label, direction, t, w, _fn = r
            v = values[mid]
            tgt = "≤ %d" % t if direction == "down" else "≥ %d" % t
            print("   %-24s %-34s 当前 %-6s 目标 %-8s 权重 %.1f"
                  % (mid, label, v, tgt, w))

    total = round(sum(dims.values()), 2)
    b_total = base.get("total")
    print("")
    print("-" * 72)
    if b_total is not None:
        print("总分 %.2f / 80（基线 %.2f，%+.2f）" % (total, b_total, total - b_total))
    else:
        print("总分 %.2f / 80" % total)
    print("-" * 72)

    if report_only:
        return 0

    if seed:
        entry = {
            "dimensions": dims,
            "metrics": values,
            "total": total,
        }
        save_baseline(entry)
        cur = current_spec()
        old_spec = load_spec()
        changed = [mid for mid in sorted(cur)
                   if mid not in old_spec or old_spec[mid] != cur[mid]]
        covered = {ch.get("metric") for ch in load_spec_changes()}
        uncovered = [m for m in changed if m not in covered]
        if uncovered and old_spec:
            print("")
            print("❌ `--seed` 拒绝写入规格段：这些指标的规格变了却没有 ADR 迁移记录：")
            for m in uncovered:
                print("   %s" % m)
            print("   写 ADR（或在 scan/ratchet.json 的 spec_changes 里补记录），再跑一次。")
            return 1
        if changed:
            save_spec(cur, load_spec_changes())
        print("")
        print("✅ 基线已写入（一次性初始化；此后只许变好）。")
        return 0

    if not base:
        print("")
        print("❌ 还没有基线。先跑 `python scan/scorecard.py --seed` 把当前实况记下来。")
        return 1

    if spec_issues:
        print("")
        print("❌ 记分卡的规格变了，但没留下 ADR 迁移记录（ADR-0011）：")
        for p in spec_issues:
            print("   %s" % p)
        print("")
        print("   改指标定义（口径、阈值、权重、取数函数）必须先写 ADR，")
        print("   并在 scan/ratchet.json 的 spec_changes 里记一笔。")
        return 1

    bad_dims = []
    for dim in DIMENSIONS:
        b = base.get("dimensions", {}).get(dim)
        if b is not None and dims[dim] < b - 1e-9:
            bad_dims.append((dim, b, dims[dim]))

    bad_metrics = []
    for mid in sorted(base.get("metrics", {})):
        old = base["metrics"][mid]
        new = values.get(mid)
        if new is None:
            continue
        if regressed(mid, old, new):
            bad_metrics.append((mid, old, new))

    if update:
        if bad_dims or bad_metrics:
            print("")
            print("❌ 有退步，`--update` 拒绝写入（基线只许变好）：")
            for dim, b, n in bad_dims:
                print("   %s：%.2f → %.2f" % (dim, b, n))
            for mid, o, n in bad_metrics:
                print("   %s：%s → %s" % (mid, o, n))
            return 1
        entry = {
            "dimensions": dims,
            "metrics": values,
            "total": total,
        }
        save_baseline(entry)
        cur = current_spec()
        if cur != load_spec():
            save_spec(cur, load_spec_changes())
        print("")
        print("✅ 基线已更新（只涨不跌）。")
        return 0

    if bad_dims or bad_metrics:
        print("")
        if bad_dims:
            print("❌ 有维度掉分：")
            for dim, b, n in bad_dims:
                print("   %s：%.2f → %.2f" % (dim, b, n))
        if bad_metrics:
            print("❌ 有指标退步：")
            for mid, o, n in bad_metrics:
                print("   %s：%s → %s（%s）" % (mid, o, n, metric_direction(mid)))
        print("")
        print("   记分卡只许往上走。修代码，或者写 ADR 说明为什么这次是退步。")
        return 1

    print("")
    print("✅ 八维全部不退步（总分 %.2f）。" % total)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
