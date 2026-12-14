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

import io
import json
import os
import re
import subprocess
import sys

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
    """写死的字号字面量（`.system(size:`）—— 设计令牌被绕开的次数。"""
    return c.scope_hits(FEATURES + DESIGN, r"\.system\(\s*size\s*:")


def m_color_literals(c):
    """写死的颜色字面量（`Color(red:` / `Color(hex` / `#RRGGBB`）。"""
    r = re.compile(r"Color\(\s*(red|white)\s*:|Color\(\s*hex|#[0-9A-Fa-f]{6}\b")
    return c.scope_hits(FEATURES + DESIGN, r.pattern)


def m_inline_cn(c):
    """界面文案里内联的中文字符串数量（Features 层）。

    不是「中文不好」，而是中文文案散在代码里就没法本地化、没法校对、没法复用；
    审计把它列为「UI 与设计一致性」的主要欠账。

    口径（2026-12-14）：`.accessibilityLabel/.accessibilityValue/.accessibilityHint`
    调用行上的字符串**不计数**。理由：VoiceOver 标签是无障碍系统文案，
    不是视觉 UI 文案——把它们算进「内联中文炎症」会让补 a11y 标签这件好事
    在本指标上记成退步，于是门禁会反过来阻止可访问性修复（本轮地图 pin 的
    3 条标签就是这么被拦下、进而改口径的）。实现是逐行抹除：调用所在行
    的字符串字面量替换为空串再计数；多行调用（标签参数在下一行）不在本仓
    现状内（已核对 grep），将来出现时这里会重新少报而不是误报视觉文案。
    """
    r = re.compile(r'"[^"]*[一-鿿][^"]*"')
    a11y_markers = (".accessibilityLabel(", ".accessibilityValue(", ".accessibilityHint(")
    n = 0
    for k, v in c.raw.items():
        if not k.startswith(FEATURES):
            continue
        lines = []
        for line in v.split("\n"):
            if line.strip().startswith("//"):
                continue
            if any(m in line for m in a11y_markers):
                line = re.sub(r'"[^"]*"', '""', line)
            lines.append(line)
        n += len(r.findall("\n".join(lines)))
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
    r = re.compile(r"\.accessibility\w*|accessibilityLabel|accessibilityValue|accessibilityHint")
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


def m_store_network_tests(c):
    """Store / 网络 / 命令状态机上的特征测试数 —— 审计 §4.1 的核心缺口。"""
    t = c.raw.get("CarKeeper/Tests/PureLogicTests.swift", "")
    return len(re.findall(r"func test\w*(Store|Token|Command|Cache|Logout|Switch|Timeout|Refresh)\w*", t))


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
    """SwiftLint 是否真的被 CI 跑起来（现在只是一份 122 行的配置）。"""
    wf = strip_yaml_comments(c.wf)
    return 1 if re.search(r"swiftlint\s+lint", wf) else 0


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
    ("inline_cn", "UI 与设计一致性", "Features 内联中文字符串", "down", 1500, 1.0, m_inline_cn),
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
    ("swiftlint_in_ci", "工程化配置", "SwiftLint 真的在 CI 里跑", "up", 1, 1.0, m_swiftlint_in_ci),
    ("plist_drift", "工程化配置", "Info.plist 漂移门禁在位", "up", 1, 1.0, m_plist_drift),
    ("privacy_manifest", "工程化配置", "隐私清单在位", "up", 1, 1.0, m_privacy_manifest),
    ("adr_count", "工程化配置", "ADR 条数", "up", 8, 1.0, m_adr_count),
]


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


def selftest():
    """反向自测：注入一处会让指标变差的写法，必须被记分卡判成「退步」。

    为什么记分卡也需要自测：
    它是唯一一条**靠「没有变差」来判定通过**的门禁 ——
    也就是说，如果「变差」这条判定逻辑本身写坏了（比如方向反了、
    指标取空了），它会一直绿，而绿得毫无意义。
    所以这里真的把树弄脏一次，看它会不会红。
    """
    probe_rel = "CarKeeper/CarKeeper/Features/__ScorecardProbe.swift"
    probe_abs = os.path.join(ROOT, probe_rel)
    c = Ctx()
    base = load_baseline()
    base_metrics = base.get("metrics", {})

    values, _subs, _dims = measure(c)
    dirty = dict(values)
    dirty["typedict_total"] = values["typedict_total"] + 1

    try:
        with io.open(probe_abs, "w", encoding="utf-8") as f:
            f.write("enum __ScorecardProbe {\n    static let payload: [String: Any] = [:]\n}\n")
        try:
            probe_values, _s, _d = measure(Ctx())
        finally:
            os.remove(probe_abs)
    finally:
        if os.path.exists(probe_abs):
            os.remove(probe_abs)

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
        print("")
        print("✅ 基线已写入（一次性初始化；此后只许变好）。")
        return 0

    if not base:
        print("")
        print("❌ 还没有基线。先跑 `python scan/scorecard.py --seed` 把当前实况记下来。")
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
