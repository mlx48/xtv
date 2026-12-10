#!/usr/bin/env bash
# 提交/推送前的隐私自检：查绝对路径、真名、手机号、邮箱、内网地址、密钥字样
set -u
cd "$(dirname "$0")/.." || exit 1
fail=0
scan() {
  local label="$1" re="$2"
  local hits
  # 示例值（如 192.168.1.10、xxx.com）不算泄露
  hits=$(git grep -n -I -E "$re" -- . ':!scripts/privacy_scan.sh' ':!*.min.js' ':!*.min.css' 2>/dev/null | grep -v '如 192\.168' | head -20)
  if [ -n "$hits" ]; then
    echo "⚠️  $label"
    echo "$hits"
    fail=1
  fi
}
scan "本机绝对路径（含用户名）" "/Users/[A-Za-z0-9._-]+/|C:\\\\Users\\\\"
scan "手机号" "1[3-9][0-9]{9}"
scan "邮箱" "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"
scan "内网地址" "192\.168\.|10\.[0-9]+\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\."
scan "疑似密钥" "(api[_-]?key|secret|passwd|password)\\s*[:=]\\s*[\"'][^\"']{8,}"
[ $fail -eq 0 ] && echo "✅ 隐私自检通过"
exit $fail
