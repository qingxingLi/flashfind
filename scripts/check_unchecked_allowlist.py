#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
`@unchecked Sendable` 的允许名单守卫（CI 用）。

审查报告 P0-1 指出：`@unchecked Sendable` 一旦写下去，编译器就不再检查共享状态，
安全性只剩注释。整改完成后本仓只剩两类：
  1. 锁/队列原语本身（`LockedBox`、`SerialQueueBox`、`ReachabilityCacheBox`）
  2. 设计上必须用锁的同步回调位置（AppKit / NWConnection / socket / 文件协调器）
     —— 这些都**不能改成 actor**，因为调用方是同步回调

本脚本把这两类写成名单：**名单之外出现任何一条就失败**。新加一处必须先想清楚
属于哪一类，并在这里登记理由。

用法：python3 scripts/check_unchecked_allowlist.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = ROOT / "Sources"

# 类型名 → 归类理由（写清楚，别只写"必须"）
ALLOWED = {
    "LockedBox": "锁原语本身",
    "SerialQueueBox": "串行队列原语本身",
    "ReachabilityCacheBox": "锁原语（60 秒 TTL 缓存）",
    "ProbeGate": "NWConnection 同步回调 + 超时定时器，actor 接不上",
    "QuickLookPreview": "AppKit QuickLook datasource 在自己的线程回调",
    "ResumeBox": "NSFileCoordinator 同步回调 + 超时，一次性续接闸门",
    "AuthorityListener": "Unix socket 接受/读/写跨线程，内部全由锁保护",
    "SourceExecutionHandle": "不可变句柄，所有 accessor 都是 @MainActor",
}

DECL = re.compile(r"(?:final\s+)?class\s+(\w+)[^\n]*@unchecked Sendable")


def main() -> int:
    found = {}
    for path in sorted(SOURCES.rglob("*.swift")):
        if "CSQLite" in str(path):
            continue
        for lineno, line in enumerate(path.read_text(encoding="utf-8").split("\n"), 1):
            if line.strip().startswith("///") or line.strip().startswith("//"):
                continue
            match = DECL.search(line)
            if match:
                found[match.group(1)] = f"{path.relative_to(ROOT)}:{lineno}"

    unknown = sorted(name for name in found if name not in ALLOWED)
    missing = sorted(name for name in ALLOWED if name not in found)
    print(f"@unchecked Sendable：{len(found)} 处（名单 {len(ALLOWED)} 处）")
    for name, where in sorted(found.items()):
        print(f"  {name:22} {where}  —— {ALLOWED.get(name, '❌ 未登记')}")
    if unknown:
        print("✗ 名单之外的新增：", ", ".join(unknown), file=sys.stderr)
        return 1
    if missing:
        print("✗ 名单里有、代码里已不存在（请从名单删掉）：", ", ".join(missing), file=sys.stderr)
        return 1
    print("✓ 全部在允许名单内")
    return 0


if __name__ == "__main__":
    sys.exit(main())
