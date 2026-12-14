#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
_swift.py —— scan/ 下各检查器共用的 Swift 源码扫描工具

为什么单独一个模块（三条理由，都是踩过的坑）：

  ① **注释必须是字符串感知的**。`https://example.com` 里的 `//` 不是注释，
     `NSLog("a//b")` 里的也不是。用正则找注释，这两种都会被算进去 ——
     于是门禁一上线就是一片红，而红的原因是**它自己数错了**。
     这正是本仓库反复踩的那一类坑：门禁给出的信号不可信，于是没人看它。

  ② **剥注释与剥字符串只做一次**。`_ratchet.strip_noise` 已经在做这件事；
     在这里再写一份就会漂 —— 两份实现不同，改一处忘另一处，
     于是「同一个符号在两个门禁里命中情况不一样」，没人说得清为什么。
     所以本模块是那一份的实现，`_ratchet.strip_noise` 改成调用它。

  ③ **一次扫描，两种结果**。注释的位置与剥干净的代码是同一次扫描的产物，
     分两次扫就会在「多行字符串 + 块注释」这种边上给出不同的行号。

本模块是共享模块（`_` 前缀），不是门禁；`scan/paths.py` 明确把 `_` 前缀排除在
「必须被工作流点名」之外，所以它不需要进 CI 清单。
"""

import io
import os


def read_source(path):
    """读一个文件（容错编码 —— 读不动不该让门禁崩，崩了会被误读成「门禁红了」）。"""
    with io.open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def scan_source(src):
    """一次扫描给出两样东西。

    返回 (comments, stripped)：
      · comments —— [(行号, 原文, 是否 MARK 导航注释), ...]
        行号从 1 开始；块注释只算一条（按它的起始行记）。
        MARK 判定：行注释去掉前导空白后以 `// MARK` 开头（Swift 的分区导航惯例）。
      · stripped —— 注释与字符串字面量都换成空白（换行保留），其余原样。

    为什么把 MARK 单独分一类：`// MARK: -` 是**导航**（在 Xcode 里跳转用），
    它不承载解释；本项目的约定是「不写解释性注释，设计决策写 docs/ADR/」。
    把两者混在一起判，门禁就会开始管跳转点，那不是它该管的事。
    """
    comments = []
    out = []
    i = 0
    n = len(src)
    line = 1
    while i < n:
        c = src[i]
        if c == "/" and i + 1 < n and src[i + 1] == "/":
            j = src.find("\n", i)
            j = n if j < 0 else j
            text = src[i:j]
            stripped_text = text.strip()
            is_mark = stripped_text.startswith("// MARK") or stripped_text.startswith("//MARK")
            comments.append((line, text, is_mark))
            out.append(" " * (j - i))
            i = j
            continue
        if c == "/" and i + 1 < n and src[i + 1] == "*":
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            text = src[i:j]
            comments.append((line, text, False))
            out.append("".join("\n" if ch == "\n" else " " for ch in src[i:j]))
            line += text.count("\n")
            i = j
            continue
        if c == '"':
            if src.startswith('"""', i):
                j = src.find('"""', i + 3)
                j = n if j < 0 else j + 3
                text = src[i:j]
                out.append("".join("\n" if ch == "\n" else " " for ch in text))
                line += text.count("\n")
                i = j
                continue
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == '"':
                    j += 1
                    break
                if src[j] == "\n":
                    line += 1
                j += 1
            text = src[i:j]
            out.append("".join("\n" if ch == "\n" else " " for ch in text))
            i = j
            continue
        if c == "\n":
            line += 1
        out.append(c)
        i += 1
    return comments, "".join(out)


def strip_noise(src):
    """兼容旧调用点：只要剥干净的代码。"""
    return scan_source(src)[1]


def iter_files(roots):
    """roots（仓库相对目录）下全部 .swift —— {仓库相对路径: 原文}。

    相对路径统一用 `/`（Windows 上是 `\\`），因为基线文件里存的是 `/`，
    而基线的键要跨机器可比 —— 路径分隔符一变，基线就整条失效。
    """
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = {}
    for r in roots:
        base = os.path.join(root, r)
        if not os.path.isdir(base):
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = [d for d in dirnames if d != "Resources"]
            for fn in filenames:
                if not fn.endswith(".swift"):
                    continue
                p = os.path.join(dirpath, fn)
                rel = os.path.relpath(p, root).replace(os.sep, "/")
                out[rel] = read_source(p)
    return out
