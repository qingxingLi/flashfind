#!/bin/bash
# 可选的风格检查：swiftformat（只报不改）+ swiftlint。
#
# 不进 CI 的 blocking 步骤：仓里已有大量既有代码，一次性重排会淹没真实改动。
# 本脚本的用法是「提交前跑一下，只关心自己改的文件」。
set -uo pipefail
cd "$(dirname "$0")/.."

if command -v swiftformat >/dev/null 2>&1; then
  echo "── swiftformat --lint ──"
  swiftformat --lint --config .swiftformat Sources Tests || echo "（swiftformat 有报告，未修改任何文件）"
else
  echo "未安装 swiftformat：brew install swiftformat"
fi

if command -v swiftlint >/dev/null 2>&1; then
  echo "── swiftlint ──"
  swiftlint lint --quiet || true
else
  echo "未安装 swiftlint：brew install swiftlint"
fi
