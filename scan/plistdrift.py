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
DEFAULT_PLIST = os.path.join("CarKeeper", "CarKeeper", "Resources", "Info.plist")

# XcodeGen 生成时自动补齐的标准键。它们不来自 project.yml 的 properties，
# 但出现在入库的 Info.plist 里是正常的；除此之外的任何多余键都要报错，
# 否则「手写进 plist、忘了写进 project.yml」的配置会在下一次生成时静默消失。
GENERATED_KEYS = {
    "CFBundleExecutable",
    "CFBundleIdentifier",
    "CFBundleInfoDictionaryVersion",
    "CFBundleName",
    "CFBundlePackageType",
    "CFBundleShortVersionString",
    "CFBundleSupportedPlatforms",
    "CFBundleVersion",
    "DTPlatformName",
    "DTSDKName",
    "LSRequiresIPhoneOS",
    "MinimumOSVersion",
    "UIDeviceFamily",
}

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

    with open(SPEC, encoding="utf-8") as f:
        spec = yaml.safe_load(f) or {}

    info = (((spec.get("targets") or {}).get("CarKeeper") or {}).get("info") or {})
    declared = info.get("properties") or {}
    plist_path = DEFAULT_PLIST
    declared_path = info.get("path")
    if declared_path:
        plist_path = os.path.join("CarKeeper", declared_path)
    if not os.path.isfile(plist_path):
        print(f"❌ 找不到 {plist_path}")
        return 1

    with open(plist_path, "rb") as f:
        plist = plistlib.load(f)

    problems = []
    compare(declared, plist, "Info.plist", problems)

    for key, why in STALE_KEYS.items():
        if key in plist and key not in declared:
            problems.append(f"Info.plist.{key}: 过期键仍然存在 —— {why}")

    extras = sorted(set(plist) - set(declared) - GENERATED_KEYS - set(STALE_KEYS))
    if extras:
        problems.append("Info.plist 有 project.yml 没声明、也不是 XcodeGen 自动生成的多余键："
                        + ", ".join(extras)
                        + "（下一次 `xcodegen generate` 会把它们静默丢掉）")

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
