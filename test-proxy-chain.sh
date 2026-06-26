#!/usr/bin/env bash
# 链式 HTTPS 代理验证脚本
# 拓扑: 本机 -> 中转站(direct.miyaip.online:8001, TLS) -> 直连IP(216.223.21.228:8022, TLS) -> 目标
#
# 说明:
#   两个节点都是 HTTP 代理 + tls:true,即 HTTPS 代理(对代理先做 TLS 握手)。
#   proxychains-ng 不支持 TLS-to-proxy,所以全链路只能用 Clash 跑;
#   单跳可以用 curl 8.x 的 --proxy https:// 验证。
#
# 用法:
#   ./test-proxy-chain.sh /path/to/clash-config.yaml
#   (不传配置则只跑单跳验证)

set -u

# 凭证从环境变量读取,别写进脚本(避免提交进 git 历史)
#   export PROXY_USER=...   export PROXY_PASS=...
USER_NAME="${PROXY_USER:?请先 export PROXY_USER}"
PASS="${PROXY_PASS:?请先 export PROXY_PASS}"
RELAY_HOST="${RELAY_HOST:-direct.miyaip.online}"; RELAY_PORT="${RELAY_PORT:-8001}"  # 中转站
EXIT_IP_EXPECT="216.223.21.228"                        # 期望的最终落地 IP
EXIT_SEG="216.223.21."                                 # 同段判定
TEST_URL="https://api.ip.sb/geoip"                     # 也可换 https://ipinfo.io/json
CLASH_CFG="${1:-}"

ipof() { curl -s --max-time 15 "$@" "$TEST_URL" 2>/dev/null \
         | grep -oE '"ip"[^,]*' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | head -1; }

echo "================ 单跳: 中转站 ================"
t0=$(date +%s%3N)
IP1=$(ipof --proxy-insecure --proxy "https://${USER_NAME}:${PASS}@${RELAY_HOST}:${RELAY_PORT}")
t1=$(date +%s%3N)
if [ -n "$IP1" ]; then echo "中转站出口 IP = $IP1   延迟 = $((t1-t0)) ms"
else echo "中转站握手失败(查端口/凭证/TLS)"; fi

echo
echo "================ 全链路: Clash ================"
if [ -z "$CLASH_CFG" ]; then
  echo "未提供 Clash 配置,跳过。用法: $0 /path/to/clash-config.yaml"
else
  command -v clash >/dev/null 2>&1 || command -v mihomo >/dev/null 2>&1 || {
    echo "未找到 clash/mihomo,先安装再跑"; exit 1; }
  BIN=$(command -v mihomo || command -v clash)
  "$BIN" -f "$CLASH_CFG" >/tmp/clash.log 2>&1 &
  CPID=$!; sleep 3
  t0=$(date +%s%3N)
  IPF=$(ipof -x http://127.0.0.1:7890)     # 经 PROXY 组(应选「直连IP」)
  t1=$(date +%s%3N)
  kill "$CPID" 2>/dev/null
  if [ -z "$IPF" ]; then
    echo "全链路失败,Clash 日志:"; tail -20 /tmp/clash.log
  else
    echo "最终出口 IP = $IPF   延迟 = $((t1-t0)) ms"
    if [ "$IPF" = "$EXIT_IP_EXPECT" ] || [[ "$IPF" == ${EXIT_SEG}* ]]; then
      echo "✅ 链路成功:落地就是直连IP($EXIT_IP_EXPECT)"
    else
      echo "❌ 出口不是直连IP —— dialer-proxy 没生效或链没接上(可能是中转站的IP)"
    fi
  fi
fi
