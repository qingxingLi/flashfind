#!/bin/bash
# 给 Muse（或任何人）用的一条命令版桥：不需要 MCP 协议，直接出人话结果。
#   ./tools/muse-bridge/run.sh test            # 全量测试
#   ./tools/muse-bridge/run.sh test ProviderRegistry   # 只跑匹配用例
#   ./tools/muse-bridge/run.sh build           # debug 编译
#   ./tools/muse-bridge/run.sh build release   # release 编译
#   ./tools/muse-bridge/run.sh diff            # 看当前改动
set -u
cd "$(dirname "$0")/../.." || exit 1
case "${1:-}" in
  test)
    args=""
    [ -n "${2:-}" ] && args=",\"filter\":\"$2\""
    printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"swift_test","arguments":{%s}}}\n' "${args#,}" \
      | python3 tools/muse-bridge/mcp_server.py \
      | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); print(d["result"]["content"][0]["text"])'
    ;;
  build)
    cfg="${2:-debug}"
    printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"swift_build","arguments":{"configuration":"%s"}}}\n' "$cfg" \
      | python3 tools/muse-bridge/mcp_server.py \
      | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); print(d["result"]["content"][0]["text"])'
    ;;
  diff)
    printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"git_diff","arguments":{}}}\n' \
      | python3 tools/muse-bridge/mcp_server.py \
      | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); print(d["result"]["content"][0]["text"])'
    ;;
  *)
    echo "用法: $0 test [过滤词] | build [debug|release] | diff" >&2
    exit 2
    ;;
esac
