#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
swiftlintgate.py —— SwiftLint 进 CI 的硬墙：违规基线只许收缩，不许新增（ADR-0014）

为什么这一条和其他 48 条 Python 门禁不一样：
  48 条门禁都在本地 ubuntu 上秒级跑完，全是文本判据。SwiftLint 是个真正的
  Swift 工具：它要下载 67 MB 的官方 Linux 二进制、验 sha256、再对整棵源码树
  跑 `swiftlint lint --strict`。本门禁是**唯一一条**需要工具链的门禁，
  所以它的「没跑成」和「跑成了没问题」必须能被区分开 —— 于是：
    · 本地没有 swiftlint 二进制 → 跳过（本地常态，但**大声说**，不装作跑过）；
    · CI 里没有 swiftlint 二进制 → ❌ 红（CI 装了钉死版本，装不上就是环境坏了，
      绝不能因为「找不到二进制」把硬墙变成空门）。
  这正是本仓库最熟的那类坑：「没跑」与「跑了没问题」在输出上长得一模一样。

判据（棘轮，只许收紧）：
  违规按 `仓库相对路径|规则名` 计数，存进 `scan/swiftlint_baseline.json`。
    · 基线里有、现在更多 → ❌ 红（新增违规必须改代码，不许改基线蒙混）；
    · 基线里有、现在更少 → ❌ 红（基线过期了，跑 `--update` 收缩）；
    · 基线里没有、现在有 → ❌ 红（同一件事：新增）；
    · 完全一致 → ✅ 绿。
  基线同时记着 **swiftlint 版本**与 **.swiftlint.yml 的 sha256**：
    · 版本对不上 → ❌ 红（不同版本的规则集不同，基线不可比）；
    · 配置变了 → ⚠️ 提醒（尺子变了，基线必须重新生成并在 commit 里看得见）。

用法：
    python scan/swiftlintgate.py              # 门禁本体（本地没二进制 → 跳过并说明）
    python scan/swiftlintgate.py --update     # 基线收缩（只减不增；新增仍然红）
    python scan/swiftlintgate.py --seed       # 一次性生成基线（仅基线批用）
    python scan/swiftlintgate.py --quiet      # 只出汇总，不出逐条清单（build.sh --fast）
    python scan/swiftlintgate.py --out <路径> # 把基线写到别处（CI 产「收缩件」用）
    python scan/swiftlintgate.py --selftest   # 反向自测：假 lint 输出必须被报出
"""
import hashlib
import io
import json
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CONFIG = os.path.join(ROOT, "CarKeeper", ".swiftlint.yml")
BASELINE = os.path.join(ROOT, "scan", "swiftlint_baseline.json")
LINT_PATHS = ["CarKeeper", "Packages"]


def config_sha256():
    if not os.path.isfile(CONFIG):
        return ""
    with io.open(CONFIG, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def load_baseline():
    if not os.path.isfile(BASELINE):
        return None
    with io.open(BASELINE, encoding="utf-8") as f:
        return json.load(f)


def save_baseline(data, out=None):
    path = out or BASELINE
    with io.open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=True)
        f.write("\n")


def find_binary():
    return shutil.which("swiftlint")


def binary_version(binary):
    try:
        proc = subprocess.run([binary, "--version"], stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, timeout=60)
    except Exception:
        return ""
    return proc.stdout.decode("utf-8", "replace").strip()


def repo_rel(path):
    """把 lint 报出来的路径归一成**仓库相对路径**（带正斜杠）。

    为什么必须归一：基线键要跨机器可比 —— SwiftLint 报的绝对路径带着
    runner 的工作目录（`/home/runner/work/CarInfo/CarInfo/...`），
    直接存进基线就等于把机器路径写进仓库，换个 runner 全部失配。
    """
    p = str(path or "?").replace("\\", "/")
    if p.startswith("./"):
        p = p[2:]
    root = ROOT.replace("\\", "/")
    if p.startswith(root + "/"):
        return p[len(root) + 1:]
    return p


def run_lint(binary):
    cmd = [binary, "lint", "--strict", "--reporter", "json",
           "--config", "CarKeeper/.swiftlint.yml"] + LINT_PATHS
    proc = subprocess.run(cmd, cwd=ROOT, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, timeout=900)
    out = proc.stdout.decode("utf-8", "replace")
    start, end = out.find("["), out.rfind("]")
    if start < 0 or end < start:
        return None, (proc.stderr.decode("utf-8", "replace") or out)[-2000:]
    try:
        return json.loads(out[start:end + 1]), ""
    except Exception as exc:
        return None, "JSON 解析失败：%s" % exc


def count_violations(items):
    counts = {}
    for it in items or []:
        rule = str(it.get("rule_id") or it.get("rule") or "?")
        key = "%s|%s" % (repo_rel(it.get("file")), rule)
        counts[key] = counts.get(key, 0) + 1
    return counts


def compare(base, cur):
    growth, shrink = [], []
    for key in sorted(cur):
        old = base.get(key)
        if old is None:
            growth.append((key, 0, cur[key]))
        elif cur[key] > old:
            growth.append((key, old, cur[key]))
        elif cur[key] < old:
            shrink.append((key, old, cur[key]))
    for key in sorted(base):
        if key not in cur:
            shrink.append((key, base[key], 0))
    return growth, shrink


def shrunk_baseline(base, cur):
    out = {}
    for key, old in base.items():
        got = cur.get(key, 0)
        if 0 < got <= old:
            out[key] = got
    return out


def by_rule(counts):
    out = {}
    for key, n in counts.items():
        rule = key.split("|", 1)[1] if "|" in key else "?"
        out[rule] = out.get(rule, 0) + n
    return out


def by_file(counts):
    out = {}
    for key, n in counts.items():
        path = key.split("|", 1)[0] if "|" in key else key
        out[path] = out.get(path, 0) + n
    return out


def print_summary(counts, limit=15, quiet=False):
    print("  命中 %d 处 / %d 个键" % (sum(counts.values()), len(counts)))
    if quiet:
        return
    rules = by_rule(counts)
    if rules:
        print("  按规则（%d 条）：" % len(rules))
        for rule, n in sorted(rules.items(), key=lambda kv: (-kv[1], kv[0]))[:limit]:
            print("     %-42s %d" % (rule, n))
    files = by_file(counts)
    if files:
        print("  按文件（%d 个）：" % len(files))
        for path, n in sorted(files.items(), key=lambda kv: (-kv[1], kv[0]))[:limit]:
            print("     %-58s %d" % (path, n))


def main(argv):
    if "--selftest" in argv:
        return selftest()
    quiet = "--quiet" in argv
    out = None
    if "--out" in argv:
        i = argv.index("--out")
        if i + 1 >= len(argv):
            print("【swiftlintgate】--out 后面要跟一个路径")
            return 1
        out = argv[i + 1]
    binary = find_binary()
    if not binary:
        if os.environ.get("CI"):
            print("【swiftlintgate】❌ CI 里找不到 swiftlint 二进制")
            print("   硬墙装不上 = 门禁形同虚设，这里必须红。")
            return 1
        print("【swiftlintgate】未找到 swiftlint 二进制，跳过")
        print("   本地没装是常态（macOS：brew install swiftlint）")
        print("   ⚠️ 这一步**没有跑** —— CI 里它是硬墙，本地跳过不代表代码干净。")
        return 0
    version = binary_version(binary)
    items, err = run_lint(binary)
    if items is None:
        print("【swiftlintgate】❌ swiftlint 输出解析失败")
        print(err)
        return 1
    counts = count_violations(items)
    print("【swiftlintgate】SwiftLint %s 基线门禁" % version)
    print("  基线：scan/swiftlint_baseline.json（按 路径|规则 计数，只减不增）")
    print_summary(counts, quiet=quiet)
    data = load_baseline()
    if "--seed" in argv:
        old = (data or {}).get("counts") or {}
        new = {
            "version": 1,
            "swiftlint_version": version,
            "config_sha256": config_sha256(),
            "counts": counts,
        }
        save_baseline(new, out)
        print("")
        print("✅ 基线已生成：%d 处 / %d 个键（此前 %d 处）"
              % (sum(counts.values()), len(counts), sum(old.values()) if old else 0))
        if out:
            print("   已写到 %s" % out)
        if old and old != counts:
            print("   ⚠️ 与旧基线不同 —— 这次生成会覆盖它，diff 请在 commit 里看清楚。")
        print("   从现在起只许收缩、不许增。")
        return 0
    if not data:
        print("")
        print("❌ 没有 swiftlint 基线。先跑 `python3 scan/swiftlintgate.py --seed`")
        print("   把结果提交回仓库，再让 CI 来比。")
        return 1
    base_version = data.get("swiftlint_version")
    if base_version != version:
        print("")
        print("❌ 基线是 swiftlint %s 生成的，当前是 %s —— 计数不可比。"
              % (base_version, version))
        print("   不同版本的规则集不同。请装 %s，或跑 `--seed` 重新生成基线。" % base_version)
        return 1
    if data.get("config_sha256") != config_sha256():
        print("")
        print("⚠️  .swiftlint.yml 改过了（基线 sha256 %s… → 现在 %s…）"
              % (str(data.get("config_sha256"))[:8], config_sha256()[:8]))
        print("   尺子变了，基线要重新生成（`--seed`），并在 commit 里看得见这次改动。")
    base = data.get("counts") or {}
    growth, shrink = compare(base, counts)
    if growth:
        print("")
        print("❌ 新增了 %d 个键的违规（基线之外）:" % len(growth))
        for key, old, cur in growth[:20]:
            print("   %s：基线 %d → 现在 %d" % (key, old, cur))
        if len(growth) > 20:
            print("   ……还有 %d 个键" % (len(growth) - 20))
        print("")
        print("   新增必须改代码 —— `--update` 也不收新增。")
    if shrink:
        print("")
        print("❌ 有 %d 处基线已过期（违规减少了）—— 棘轮只往一个方向转:" % len(shrink))
        for key, old, cur in shrink[:20]:
            print("   %s：基线 %d → 实际 %d" % (key, old, cur))
        if len(shrink) > 20:
            print("   ……还有 %d 个键" % (len(shrink) - 20))
        print("")
        print("   跑 `python3 scan/swiftlintgate.py --update` 收缩基线。")
    if "--update" in argv:
        new = shrunk_baseline(base, counts)
        data["counts"] = new
        data["config_sha256"] = config_sha256()
        save_baseline(data, out)
        print("")
        print("   基线已收缩：%d 键 → %d 键。" % (len(base), len(new)))
        if out:
            print("   已写到 %s" % out)
        if growth:
            print("   ⚠️ 新增没有被写进基线 —— 那必须改代码。")
            return 1
        print("   ✅ 基线只减不增。")
        return 0
    if growth or shrink:
        print("")
        print("结论：有新增或基线过期，红")
        return 1
    print("✅ 无新增，且基线与实际一致")
    return 0


def selftest():
    fake = [
        {"file": ROOT.replace("\\", "/") + "/CarKeeper/Features/X.swift",
         "rule_id": "force_unwrapping", "line": 1},
        {"file": ROOT.replace("\\", "/") + "/CarKeeper/Features/X.swift",
         "rule_id": "force_unwrapping", "line": 2},
        {"file": ROOT.replace("\\", "/") + "/Packages/Tests/Y.swift",
         "rule_id": "line_length", "line": 9},
    ]
    counts = count_violations(fake)
    expected = {
        "CarKeeper/Features/X.swift|force_unwrapping": 2,
        "Packages/Tests/Y.swift|line_length": 1,
    }
    if counts != expected:
        print("❌ 反向自测失败：假 lint 计数不对：%s" % counts)
        return 1
    growth, shrink = compare({}, counts)
    if len(growth) != 2 or shrink:
        print("❌ 反向自测失败：空基线应报 2 个新增键，实际 growth=%s shrink=%s" % (growth, shrink))
        return 1
    growth2, shrink2 = compare(counts, {"CarKeeper/Features/X.swift|force_unwrapping": 1})
    if not shrink2 or growth2:
        print("❌ 反向自测失败：减少应报 shrink，实际 growth=%s shrink=%s" % (growth2, shrink2))
        return 1
    newb = shrunk_baseline(counts, {
        "CarKeeper/Features/X.swift|force_unwrapping": 1,
        "CarKeeper/Features/NEW.swift|brand_new_rule": 5,
    })
    if newb != {"CarKeeper/Features/X.swift|force_unwrapping": 1}:
        print("❌ 反向自测失败：--update 不应收新增，实际 %s" % newb)
        return 1
    if by_rule(counts) != {"force_unwrapping": 2, "line_length": 1}:
        print("❌ 反向自测失败：按规则汇总不对：%s" % by_rule(counts))
        return 1
    if by_file(counts) != {"CarKeeper/Features/X.swift": 2, "Packages/Tests/Y.swift": 1}:
        print("❌ 反向自测失败：按文件汇总不对：%s" % by_file(counts))
        return 1
    if not config_sha256():
        print("❌ 反向自测失败：读不到 .swiftlint.yml 的指纹")
        return 1
    print("✅ 反向：假 lint 输出的计数/比较/收缩/汇总都按预期报出"
          "（新增报红、减少提示收缩、新键不进基线）")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
