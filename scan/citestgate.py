#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
citestgate.py —— CI 必须在 push 上真的跑测试（不是只编译）

为什么需要它：

  2026-12-14 第一次手动跑完整 CI 才发现：`unit-tests` 只每周一 / 手动跑，
  push 上只有 `build-for-testing`（只编译）。于是 `BodyStateTests` 的一个
  真实 bug 已经红了 11 天，没人知道 —— 不是测试写得不好，
  而是**测试红了也没人知道**。

  记分卡的 `tests_on_push` 指标已经在看「有没有 push 上跑测试的 job」，
  但它可以被改 job 名 / 改写法绕过。这一条门禁直接读工作流本身：
  找一个**能在 push 上跑**且**真的执行测试命令**的 job。

判据：
  解析 `.github/workflows/ios-build.yml` 里的每个 job：
    ① 能在 push 上跑 —— 没有 `if:`（默认所有触发都跑）或 `if:` 里含 `push`；
    ② 真的执行测试命令 —— `xcodebuild test` 或 `swift test`（不是 build-for-testing）；
    ③ 有 `timeout-minutes` 且 ≤ 30。
  至少要有一个 job 同时满足 ①②③；否则红。

退出码：0 = 通过；1 = 有缺口。

用法：
    python scan/citestgate.py
    python scan/citestgate.py --selftest   # 反向自测：用假工作流验证能报出缺口
"""

import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORKFLOW = os.path.join(ROOT, ".github", "workflows", "ios-build.yml")
TEST_CMD = re.compile(r"\b(?:xcodebuild\s+test|swift\s+test)\b")


def strip_comments(text):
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


def job_blocks(wf_text):
    """→ [(job 名, job 文本)]。只认 jobs: 下两格缩进的键。"""
    if "jobs:" not in wf_text:
        return []
    _header, jobs_text = wf_text.split("jobs:", 1)
    parts = re.split(r"(?m)^  ([A-Za-z0-9_-]+):\s*$", jobs_text)
    out = []
    for i in range(1, len(parts) - 1, 2):
        out.append((parts[i], parts[i + 1]))
    return out


def audit(wf_text):
    wf = strip_comments(wf_text)
    problems = []
    ok_jobs = []
    for name, body in job_blocks(wf):
        if not TEST_CMD.search(body):
            continue
        m_if = re.search(r"(?m)^    if:\s*(.+)$", body)
        if m_if and "push" not in m_if.group(1):
            continue
        m_t = re.search(r"(?m)^    timeout-minutes:\s*(\d+)", body)
        if not m_t:
            problems.append("job %s 在 push 上跑测试，但没有 timeout-minutes" % name)
            continue
        if int(m_t.group(1)) > 30:
            problems.append("job %s 的 timeout-minutes=%s 超过 30" % (name, m_t.group(1)))
            continue
        ok_jobs.append(name)
    if not ok_jobs:
        problems.append(
            "没有任何 job 在 push 上真的跑测试 —— 只有 build-for-testing 不算；"
            "测试只在 schedule 上跑不算（红 11 天没人知道就是这么发生的）")
    return problems, ok_jobs


def selftest():
    head = "on:\n  push:\n    branches: [ main ]\njobs:\n"
    only_build = head + (
        "  build:\n"
        "    runs-on: macos-latest\n"
        "    if: github.event_name == 'push'\n"
        "    timeout-minutes: 20\n"
        "    steps:\n"
        "      - run: xcodebuild build-for-testing -scheme CarKeeper\n"
    )
    sched_only = head + (
        "  weekly:\n"
        "    runs-on: macos-latest\n"
        "    if: github.event_name == 'schedule'\n"
        "    timeout-minutes: 30\n"
        "    steps:\n"
        "      - run: xcodebuild test -scheme CarKeeper\n"
    )
    good = head + (
        "  pure:\n"
        "    runs-on: ubuntu-latest\n"
        "    if: github.event_name == 'push' || github.event_name == 'workflow_dispatch'\n"
        "    timeout-minutes: 10\n"
        "    steps:\n"
        "      - run: swift test --package-path .\n"
    )
    p1, _ = audit(only_build)
    p2, _ = audit(sched_only)
    p3, ok3 = audit(good)
    if not p1 or not p2 or p3 or ok3 != ["pure"]:
        print("❌ 反向自测失败：假工作流没有按预期判出")
        print("   only_build:", p1)
        print("   sched_only:", p2)
        print("   good:", p3, ok3)
        return 1
    print("✅ 反向：只有 build-for-testing 被拦；测试只在 schedule 被拦；push 上 swift test 通过")
    return 0


def main():
    if not os.path.isfile(WORKFLOW):
        print("❌ 找不到工作流：%s" % WORKFLOW)
        return 1
    with io.open(WORKFLOW, encoding="utf-8", errors="replace") as f:
        wf_text = f.read()
    problems, ok_jobs = audit(wf_text)
    print("【citestgate】CI 必须在 push 上真的跑测试")
    if problems:
        print("❌ 有 %d 处缺口：" % len(problems))
        for p in problems:
            print("   " + p)
        return 1
    print("✅ push 上真的跑测试的 job：%s" % "、".join(ok_jobs))
    return 0


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest())
    sys.exit(main())
