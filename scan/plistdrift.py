#!/usr/bin/env python3
"""project.yml 的 info.properties 与入库 Info.plist 的语义对账。

背景（2026-12 审计 CFG-3）：Info.plist 由 XcodeGen 从 project.yml 生成，
但它同时被 git 跟踪，最后一次修改落后 project.yml 两个月，缺了深链、
快捷操作、加密声明，定位文案也还是旧的。两个事实源各自演化，构建结果
取决于有没有跑 xcodegen。

判据：project.yml 里声明的每个键都必须在 Info.plist 里以相同的值出现；
Info.plist 里不允许出现已知的过期键（ATS 全局放行、多场景、相册写入）。
不比较 XcodeGen 自己补的标准键（CFBundleExecutable 等）。
"""

import os
import plistlib
import sys

import yaml

SPEC = os.path.join("CarKeeper", "project.yml")
PLIST = os.path.join("CarKeeper", "CarKeeper", "Resources", "Info.plist")

STALE_KEYS = {
    "NSAppTransportSecurity": "ATS 全局放行已删除（批次 0.7）",
    "UIApplicationSceneManifest": "只支持 iPhone，多场景已删除",
    "NSPhotoLibraryAddUsageDescription": "没有保存到相册的 API",
}


def compare(declared, actual, path, problems):
    if isinstance(declared, dict):
        if not isinstance(actual, dict):
            problems.append(f"{path}: 声明是字典，plist 里是 {type(actual).__name__}")
            return
        for key, value in declared.items():
            if key not in actual:
                problems.append(f"{path}.{key}: plist 缺这个键")
                continue
            compare(value, actual[key], f"{path}.{key}", problems)
        return
    if isinstance(declared, list):
        if not isinstance(actual, list):
            problems.append(f"{path}: 声明是数组，plist 里是 {type(actual).__name__}")
            return
        if len(declared) != len(actual):
            problems.append(f"{path}: 数组长度 {len(declared)} != {len(actual)}")
        for i, (d, a) in enumerate(zip(declared, actual)):
            compare(d, a, f"{path}[{i}]", problems)
        return
    if declared != actual:
        problems.append(f"{path}: 声明 {declared!r} != plist {actual!r}")


def main():
    if not os.path.isfile(SPEC):
        print(f"❌ 找不到 {SPEC}")
        return 1
    if not os.path.isfile(PLIST):
        print(f"❌ 找不到 {PLIST}")
        return 1

    with open(SPEC, encoding="utf-8") as f:
        spec = yaml.safe_load(f) or {}
    with open(PLIST, "rb") as f:
        plist = plistlib.load(f)

    info = (((spec.get("targets") or {}).get("CarKeeper") or {}).get("info") or {})
    declared = info.get("properties") or {}

    problems = []
    compare(declared, plist, "Info.plist", problems)

    for key, why in STALE_KEYS.items():
        if key in plist and key not in declared:
            problems.append(f"Info.plist.{key}: 过期键仍然存在 —— {why}")

    if problems:
        print("❌ project.yml 与 Info.plist 不一致：")
        for p in problems:
            print("   " + p)
        print("\n改法：改 project.yml 后重新跑 `xcodegen generate`，或手工同步 Info.plist。")
        return 1

    print(f"✅ Info.plist 与 project.yml 的 {len(declared)} 个声明键一致（过期键 0 个）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
