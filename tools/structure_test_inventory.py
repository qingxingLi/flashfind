#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
结构测试（把源码当字符串 grep 的测试）盘点工具。

存在理由：`AppLayerStructureTests.swift` 曾经 4,297 行、728 条 `contains(...)`。
这类测试守的是「源码长什么样」，每次正当重构都会先被它拦下来。要删得**有账可查**，
不能靠感觉；本工具按断言的性质把每个用例分类，产出 `docs/结构测试迁移清单.md`。

四类：
    prose   只断言中文文案/注释 —— 注释一改就红，没有行为价值，可删
    forbid  否定断言（`XCTAssertFalse(...contains(...))`）—— 守的是「不许再出现 X」，
            多数有真 bug 出处（例如「不许 --deep 签名」），保留
    symbol  断言某个符号/修饰符存在（`func X`、`@Published`、`final class X`）——
            编译期已经保证存在；它的价值只是「防止有人删掉这个 API」，应改接口级用例
    other   其它（字符串字面量、路径、规则文本）

用法：
    python3 tools/structure_test_inventory.py            # 写清单
    python3 tools/structure_test_inventory.py --summary   # 只打印统计
"""
import argparse, collections, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
TEST = ROOT / "Tests/FlashFindCoreTests/AppLayerStructureTests.swift"
OUT = ROOT / "docs/结构测试迁移清单.md"
CJK = re.compile(r"[\u4e00-\u9fff]")
SYMBOL = re.compile(r"^(?:@\w+|(?:public |private |final )*(?:func|var|let|class|struct|enum|actor|case)\b)")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--summary", action="store_true")
    args = parser.parse_args()

    lines = TEST.read_text(encoding="utf-8").split("\n")
    starts = [i for i, l in enumerate(lines) if re.match(r"\s*@?\w*\s*func test\w+\s*\(", l)]
    rows = []
    for index, start in enumerate(starts):
        end = starts[index + 1] if index + 1 < len(starts) else len(lines)
        body = "\n".join(lines[start:end])
        name = re.search(r"func (test\w+)", lines[start]).group(1)
        literals = re.findall(r'\.contains\("([^"]*)"\)', body)
        negatives = body.count("XCTAssertFalse(")
        if literals and all(CJK.search(s) for s in literals):
            kind = "prose"
        elif negatives > 0:
            kind = "forbid"
        elif literals and all(SYMBOL.search(s) for s in literals):
            kind = "symbol"
        else:
            kind = "other"
        rows.append((kind, end - start, name, len(literals)))

    counts = collections.Counter(r[0] for r in rows)
    total_lines = sum(r[1] for r in rows)
    if args.summary:
        print(f"{len(rows)} 个用例 / {total_lines} 行")
        for kind, n in counts.most_common():
            print(f"  {kind:7} {n:3} 个 / {sum(r[1] for r in rows if r[0]==kind)} 行")
        return 0

    out = ["# 结构测试迁移清单", "",
           "由 `tools/structure_test_inventory.py` 生成。分类含义见该脚本头部注释。",
           "",
           f"合计 **{len(rows)} 个用例 / {total_lines} 行**；分类："
           + "，".join(f"{k} {v}" for k, v in counts.most_common()),
           "",
           "迁移顺序（审查报告 P1-4）：prose 直接删 → forbid 保留并补 bug 编号 → "
           "symbol 改成接口级用例 → other 逐条判断。",
           "",
           "| 分类 | 行数 | 用例 | 建议 |", "| --- | ---: | --- | --- |"]
    advice = {"prose": "直接删（注释一改就红）",
              "forbid": "保留，补上对应 bug 的出处",
              "symbol": "改为接口级用例；编译期已保证存在",
              "other": "逐条判断：行为断言保留，实现细节迁走"}
    for kind in ["prose", "symbol", "other", "forbid"]:
        members = [r for r in rows if r[0] == kind]
        if not members:
            continue
        out.append(f"| `{kind}` | {sum(r[1] for r in members)} | "
                   f"{'、'.join(f'`{r[2]}`' for r in members[:8])}"
                   f"{' …' if len(members) > 8 else ''} | {advice[kind]} |")
    out += ["", "## 明细", "", "| # | 分类 | 行数 | 用例 | contains 条数 |", "| ---: | --- | ---: | --- | ---: |"]
    for i, (kind, n, name, lit) in enumerate(sorted(rows, key=lambda r: -r[1]), 1):
        out.append(f"| {i} | `{kind}` | {n} | `{name}` | {lit} |")
    OUT.write_text("\n".join(out) + "\n", encoding="utf-8")
    print(f"已写入 {OUT}：{len(rows)} 个用例 / {total_lines} 行")
    for kind, n in counts.most_common():
        print(f"  {kind:7} {n:3} 个")
    return 0


if __name__ == "__main__":
    sys.exit(main())
