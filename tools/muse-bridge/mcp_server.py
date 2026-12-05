#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
FlashFind ↔ Muse 的 MCP 桥（stdio）。

Muse 支持项目级 `.mcp.json`：把它指向本脚本，Muse 在项目里干活时就能直接调
`swift_build` / `swift_test` / `git_diff`，自己拿到编译与测试结果。

约定：
- **只暴露白名单命令**，不接受任意 shell（参数只允许配置名、过滤词、路径前缀）。
- stdout 只走协议；人类可读的诊断一律走 stderr。
- 输出截断到 8 KB（尾部），避免把整份编译日志塞进模型上下文。
"""
import json
import os
import re
import subprocess
import sys

CLIENT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORKSPACE = os.path.dirname(os.path.dirname(os.path.dirname(CLIENT)))  # 项目根
MAX_OUTPUT = 8_000

TOOLS = [
    {
        "name": "swift_build",
        "description": "编译 FlashFind 客户端。configuration=debug|release；可选 product 限定目标。返回是否成功与关键错误行。",
        "inputSchema": {
            "type": "object",
            "properties": {
                "configuration": {"type": "string", "enum": ["debug", "release"]},
                "product": {"type": "string", "description": "可选，例如 FlashFind2App"},
            },
        },
    },
    {
        "name": "swift_test",
        "description": "跑 FlashFind 的 Swift 全量测试（约 30 秒），返回通过/失败条数与失败用例名。可选 filter 只跑匹配的用例。",
        "inputSchema": {
            "type": "object",
            "properties": {"filter": {"type": "string", "description": "可选，XCTest 过滤词"}},
        },
    },
    {
        "name": "git_diff",
        "description": "看工作区当前改了什么：git status 摘要 + diff 统计。只读。",
        "inputSchema": {"type": "object", "properties": {}},
    },
]


def run(argv, timeout):
    try:
        proc = subprocess.run(argv, cwd=CLIENT, capture_output=True, text=True, timeout=timeout)
        return proc.returncode, (proc.stdout or "") + (proc.stderr or "")
    except subprocess.TimeoutExpired:
        return 124, f"超时（>{timeout} 秒）"
    except Exception as exc:  # noqa: BLE001
        return 1, f"无法执行：{exc}"


def tail(text):
    text = text.strip()
    return text if len(text) <= MAX_OUTPUT else "…（前文已省略）…\n" + text[-MAX_OUTPUT:]


def swift_build(args):
    configuration = args.get("configuration", "debug")
    if configuration not in ("debug", "release"):
        return True, "configuration 只能是 debug 或 release"
    argv = ["swift", "build", "--disable-sandbox", "--only-use-versions-from-resolved-file"]
    if configuration == "release":
        argv.append("-c")
        argv.append("release")
    product = args.get("product")
    if product:
        if not re.fullmatch(r"[A-Za-z0-9_]+", product):
            return True, "product 只能包含字母、数字、下划线"
        argv += ["--product", product]
    code, output = run(argv, 900)
    errors = [line for line in output.split("\n") if re.search(r"error:|Build complete", line)]
    summary = "编译成功" if code == 0 else "编译失败"
    body = "\n".join(errors[-40:]) if errors else tail(output)
    return code != 0, f"{summary}（exit {code}）\n\n{tail(body)}"


def swift_test(args):
    argv = ["swift", "test", "--disable-sandbox", "--only-use-versions-from-resolved-file"]
    flt = args.get("filter")
    if flt:
        if not re.fullmatch(r"[A-Za-z0-9_.|]+", flt):
            return True, "filter 只能包含字母、数字、下划线、点、竖线"
        argv += ["--filter", flt]
    code, output = run(argv, 1200)
    executed = re.findall(r"Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures?", output)
    failed = re.findall(r"error: -\[([^\]]+)\]", output)
    head = "测试通过" if code == 0 else "测试失败"
    lines = [head + f"（exit {code}）"]
    if executed:
        total, skipped, failures = executed[-1]
        lines.append(f"Executed {total} tests, {skipped or 0} skipped, {failures} failures")
    if failed:
        lines.append("失败用例：\n" + "\n".join(dict.fromkeys(failed))[:2000])
    lines.append(tail(output))
    return code != 0, "\n\n".join(lines)


def git_diff(_args):
    argv = ["git", "-C", WORKSPACE, "status", "--short"]
    code, status = run(argv, 60)
    _, stat = run(["git", "-C", WORKSPACE, "diff", "--stat"], 60)
    return code != 0, f"git status --short:\n{tail(status)}\n\ngit diff --stat:\n{tail(stat)}"


HANDLERS = {"swift_build": swift_build, "swift_test": swift_test, "git_diff": git_diff}


def reply(msg_id, result):
    sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": msg_id, "result": result}, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def error(msg_id, code, message):
    sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": msg_id, "error": {"code": code, "message": message}}, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except json.JSONDecodeError:
            continue
        method = message.get("method")
        msg_id = message.get("id")
        if method == "initialize":
            reply(msg_id, {
                "protocolVersion": message.get("params", {}).get("protocolVersion", "2024-11-05"),
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "flashfind-bridge", "version": "0.1.0"},
            })
        elif method == "tools/list":
            reply(msg_id, {"tools": TOOLS})
        elif method == "tools/call":
            params = message.get("params") or {}
            name = params.get("name")
            handler = HANDLERS.get(name)
            if not handler:
                reply(msg_id, {"content": [{"type": "text", "text": f"未知工具：{name}"}], "isError": True})
                continue
            is_error, text = handler(params.get("arguments") or {})
            reply(msg_id, {"content": [{"type": "text", "text": text}], "isError": is_error})
        elif msg_id is not None:
            error(msg_id, -32601, f"不支持的方法：{method}")


if __name__ == "__main__":
    main()
