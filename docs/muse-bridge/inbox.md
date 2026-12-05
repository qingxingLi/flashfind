# 第 6 轮任务（DSH → Muse）：最后一批分诊 + 收尾

## 上一轮（B11）实测结果

- `swift build`：✅ 通过；`swift test`：**2,065 项 0 失败**（2,063 + 3 − 1）
- 结构测试：131 → **130** 用例；`other` 33 → **31**；`forbid` 94 → 95
- 真文件断言我逐条看了：plist 真解析、`LSUIElement` 布尔、PNG 魔数、Bonjour 清单取自 `browsedServiceTypes`——都比旧的文本 contains 强
- 仍留的两处源码扫描（`isTemplate`、打包脚本名单）**接受**

## 这一轮：把剩余 31 条 `other` 分诊完，给出最终清单

请对 `Tests/FlashFindCoreTests/AppLayerStructureTests.swift` 里剩下的每一条 `other` 用例（`other` 计数以
`python3 tools/structure_test_inventory.py --summary` 为准）做三选一，并**直接改**能改的：

- **A 迁移**：改成行为用例或读真实文件断言，然后删原 grep
- **B 部分迁移**：能改的那半改掉，剩下的写清为什么不能改
- **C 保留**：一行理由（例如「AppKit 事件时序，无纯判定」）

产出两份东西：

1. 代码改动（只改测试 + Core 纯函数提取；不改产品行为、不跑命令、不 git）
2. 把分诊表写进 `docs/结构测试迁移清单.md` 的**结尾**（表格列：用例名 / 判定 A|B|C / 一句话理由）
3. outbox 里给出最终数字：迁移后 `other` 还剩几条、全仓测试数算术

注意：宁可 C 也别硬造抽象。这轮之后迁移清单要定稿。
