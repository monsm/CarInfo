#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
pkgdrift.py —— Swift Package 与 App 源码树不许漂移

为什么需要它：

  Batch 1 起仓库根有一个 Swift Package（CarKeeperCore）：它**不复制源码**，
  而是用 `path` + `sources` 直接指向 App 源码树里的几个纯逻辑文件，
  在 ubuntu 的 `swift test` 上跑一部分纯函数测试。

  这带来两个新的漂移面，而 `scan/paths.py` 的 stray_swift 只看
  `CarKeeper/**/*.swift`，看不到 `Packages/`：
    ① Package 里列的文件被改名/删除 → 只有 SwiftPM 才报错，本地门禁看不见；
    ② 有人往 Package 的 sources 里加/改了 import 了 Apple 框架的文件
       （UIKit / SwiftUI / CoreLocation / Security …）—— 在 macOS 上能编过，
       只有在 ubuntu 的 `swift test` 上才炸，而那是 CI 才知道的事。

判据（Package.swift 存在时；不存在则跳过通过）：
  ① 每个 target 显式列出的 sources 文件必须存在，
     且（非 testTarget 的）必须落在 project.yml 声明的 App 源码树之内；
  ② Package 纳入编译的文件不得 import 非 Foundation 的 Apple 框架
     （UIKit/SwiftUI/CoreLocation/Security/UserNotifications/CoreGraphics/
       Combine/MapKit/AppIntents/LocalAuthentication/os/AVFoundation/SwiftData）；
  ③ `Packages/` 下的测试文件必须落在某个 testTarget 的 path 下
     （否则它永远不被编译 —— 写了等于没写）。

退出码：0 = 通过；1 = 有漂移。

用法：
    python scan/pkgdrift.py
    python scan/pkgdrift.py --selftest   # 反向自测：缺文件/非法 import 必须被报出
"""

import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PKG = os.path.join(ROOT, "Package.swift")
SPEC = os.path.join(ROOT, "CarKeeper", "project.yml")
PKGS_DIR = os.path.join(ROOT, "Packages")

FORBIDDEN_IMPORTS = {
    "UIKit", "SwiftUI", "CoreLocation", "Security", "UserNotifications",
    "CoreGraphics", "Combine", "MapKit", "AppIntents", "LocalAuthentication",
    "os", "AVFoundation", "SwiftData", "CoreData",
}

IMPORT_RE = re.compile(r"(?m)^\s*(?:@\w+\s+)*import\s+(\w+)")


def parse_targets(text):
    """从 Package.swift 文本里抠出 target 块：kind/name/path/sources。

    不是完整的 Swift 解析器 —— 只认这个仓库自己写的那种单行参数写法；
    解析不出来（0 个 target）时门禁会直接报错，而不是默默放过。
    """
    out = []
    for m in re.finditer(r"\.(target|testTarget)\s*\(", text):
        kind = m.group(1)
        i = m.end() - 1
        depth = 0
        j = i
        while j < len(text):
            if text[j] == "(":
                depth += 1
            elif text[j] == ")":
                depth -= 1
                if depth == 0:
                    break
            j += 1
        body = text[i + 1:j]
        nm = re.search(r'name:\s*"([^"]+)"', body)
        pm = re.search(r'path:\s*"([^"]+)"', body)
        sm = re.search(r"sources:\s*\[(.*?)\]", body, re.S)
        out.append({
            "kind": kind,
            "name": nm.group(1) if nm else "",
            "path": pm.group(1) if pm else "",
            "sources": re.findall(r'"([^"]+)"', sm.group(1)) if sm else None,
        })
    return out


def _within(path, roots):
    p = os.path.normpath(path)
    for r in roots:
        r = os.path.normpath(r)
        if p == r or p.startswith(r + os.sep):
            return True
    return False


def audit(targets, root, read_file, test_files, app_roots):
    problems = []
    test_roots = []
    for t in targets:
        base = os.path.normpath(os.path.join(root, t["path"])) if t["path"] \
            else os.path.normpath(os.path.join(root, "Sources", t["name"]))
        if t["kind"] == "testTarget":
            test_roots.append(base)
        files = []
        if t["sources"]:
            for s in t["sources"]:
                files.append(os.path.normpath(os.path.join(base, s)))
        else:
            files = [os.path.normpath(f) for f in test_files if _within(f, [base])]
        for f in files:
            txt = read_file(f)
            if txt is None:
                problems.append("target %s 声明的源文件不存在：%s" % (t["name"], f))
                continue
            if t["kind"] != "testTarget" and not _within(f, app_roots):
                problems.append("target %s 的文件不在 project.yml 的 App 源码树内：%s"
                                % (t["name"], f))
            for m in IMPORT_RE.finditer(txt):
                mod = m.group(1)
                if mod in FORBIDDEN_IMPORTS:
                    problems.append("%s 里 import 了 %s —— Linux 工具链没有这个 Apple 框架"
                                    % (os.path.relpath(f, root).replace(os.sep, "/"), mod))
    for f in test_files:
        if not _within(f, test_roots):
            problems.append("Packages/ 下的测试文件不属于任何 testTarget：%s"
                            % os.path.relpath(f, root).replace(os.sep, "/"))
    return problems


def collect():
    if not os.path.isfile(PKG):
        return None, []
    with io.open(PKG, encoding="utf-8", errors="replace") as f:
        pkg_text = f.read()
    targets = parse_targets(pkg_text)
    if not targets:
        return targets, ["Package.swift 存在但解析不出任何 target"]

    def read_file(path):
        if not os.path.isfile(path):
            return None
        with io.open(path, encoding="utf-8", errors="replace") as f:
            return f.read()

    test_files = []
    if os.path.isdir(PKGS_DIR):
        for dirpath, _dn, fns in os.walk(PKGS_DIR):
            for fn in fns:
                if fn.endswith(".swift"):
                    test_files.append(os.path.normpath(os.path.join(dirpath, fn)))

    sys.path.insert(0, os.path.join(ROOT, "scan"))
    from paths import declared_paths, SPEC_DIR
    app_roots = []
    for p in declared_paths(SPEC):
        app_roots.append(os.path.normpath(os.path.join(SPEC_DIR, p.rstrip("/"))))

    return targets, audit(targets, ROOT, read_file, test_files, app_roots)


def selftest():
    root = os.path.normpath(os.path.join(ROOT, "selftest_fake"))
    pkg_text = (
        'let package = Package(\n'
        '    targets: [\n'
        '        .target(name: "Core", path: "App", sources: ["A.swift", "Missing.swift"]),\n'
        '        .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Packages/T"),\n'
        '    ]\n'
        ')\n'
    )
    targets = parse_targets(pkg_text)
    files = {
        os.path.normpath(os.path.join(root, "App", "A.swift")):
            "import Foundation\nimport SwiftUI\n",
    }
    test_files = [os.path.normpath(os.path.join(root, "Packages", "T", "T.swift"))]
    problems = audit(targets, root, lambda p: files.get(p), test_files,
                     [os.path.normpath(os.path.join(root, "App"))])
    joined = "\n".join(problems)
    ok = ("Missing.swift" in joined and "SwiftUI" in joined)
    if not ok:
        print("❌ 反向自测失败：缺源文件 / 非法 import 没有按预期报出")
        print(joined)
        return 1
    print("✅ 反向：缺失源文件与非法 import 都已报出")
    return 0


def main():
    targets, problems = collect()
    print("【pkgdrift】Swift Package 与 App 源码树不许漂移")
    if targets is None:
        print("✅ Package.swift 不存在 —— 本门禁跳过（没有 Package 就没有漂移面）。")
        return 0
    if problems:
        print("❌ 有 %d 处漂移：" % len(problems))
        for p in problems:
            print("   " + p)
        return 1
    print("✅ Package 的 %d 个 target 与 App 源码树一致，无非法 import。" % len(targets))
    return 0


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest())
    sys.exit(main())
