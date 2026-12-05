#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
把 README 里**会漂移的数字**从权威来源重新算出来写回去。

为什么需要它：README 曾经写着「当前版本 1.1.3」「1321 项测试」，而实际是
1.1.74 / 2006 项。数字手写进文档就一定会过期，而且过期后没人敢确定哪句是真的。

用法：
    python3 scripts/update-readme-numbers.py           # 就地更新
    python3 scripts/update-readme-numbers.py --check   # 只检查，漂移则退出码 1（CI 用）

权威来源：
    版本  Resources/Packaging/Info.plist 的 CFBundleShortVersionString
    测试数 Tests/**/*.swift 里 `func test` 的条数
"""
import argparse, pathlib, plistlib, re, sys

CLIENT = pathlib.Path(__file__).resolve().parent.parent
README = CLIENT / "README.md"
PLIST = CLIENT / "Resources/Packaging/Info.plist"


def authoritative():
    version = plistlib.loads(PLIST.read_bytes())["CFBundleShortVersionString"]
    tests = 0
    for path in sorted((CLIENT / "Tests").rglob("*.swift")):
        # 允许 `@MainActor func testX()` 这种同行前置属性：只匹配 `func test`
        # 会少算三十多个用例（实测 1969 vs 2006），那个数字写进 README 就是新的漂移。
        tests += len(re.findall(r"^\s*(?:@\w+\s+)*func test\w*\s*\(",
                                path.read_text(encoding="utf-8"), re.M))
    return version, tests


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()

    version, tests = authoritative()
    text = README.read_text(encoding="utf-8")
    updated = re.sub(r"(\*\*当前版本\*\*：)[0-9][0-9A-Za-z.\-]*", rf"\g<1>{version}", text)
    # 测试数只改「<数字> 项」这种明确指向 Swift 套件的写法，避免误伤别处的数字。
    updated = re.sub(r"Swift 全量 \d+ 项", f"Swift 全量 {tests} 项", updated)
    updated = re.sub(r"# \d+ 项", f"# {tests} 项", updated)

    if updated == text:
        print(f"README 数字与来源一致：版本 {version}，测试 {tests} 项")
        return 0
    if args.check:
        print(f"✗ README 数字已漂移：应为版本 {version}、测试 {tests} 项", file=sys.stderr)
        return 1
    README.write_text(updated, encoding="utf-8")
    print(f"已更新 README：版本 {version}，测试 {tests} 项")
    return 0


if __name__ == "__main__":
    sys.exit(main())
