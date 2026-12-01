#!/bin/sh
# ===================================================================
# tailscale-autoapprove.sh — 永久写死 Tailscale 子网路由自动批准
# 适用: AX3600 / OpenWrt 25.12 / Tailscale 1.104
#
# 原理: 往云端 tailnet policy(ACL) 写入 autoApprovers.routes,
#       让 192.168.1.0/24 的子网路由宣告被自动批准,
#       以后重置路由/重新登录都不用再网页手动点"批准"。
#
# 网络: 本机直连 api.tailscale.com 不通(SNI 干扰),
#       走本地 Xray SOCKS 代理 127.0.0.1:1070 访问。
#
# ===== 一次性准备(只需做一次) =====
#   1) 浏览器打开 https://login.tailscale.com/admin/settings/keys
#      生成一个 API token (tskey-api- 开头), Expiration 选最长
#   2) 在路由器执行(把 xxxx 换成你的 token):
#      echo -n 'tskey-api-xxxxx' > /root/.ts_api_token
#      chmod 600 /root/.ts_api_token
#
# ===== 使用 =====
#   /root/tailscale-autoapprove.sh get     # 读取并备份当前 ACL
#   /root/tailscale-autoapprove.sh apply   # 合并 autoApprovers 并写回云端
#   /root/tailscale-autoapprove.sh renew   # 撤销+重新宣告路由,触发自动批准
#   /root/tailscale-autoapprove.sh verify  # 查看路由批准状态
#   /root/tailscale-autoapprove.sh all     # 依次执行以上全部
# ===================================================================

set -e

TOKEN_FILE=/root/.ts_api_token
BACKUP=/root/backup/acl.before-autoapprove.json
WORK=/tmp/ts-acl-merged.json
RAW=/tmp/ts-acl-raw.json
API="https://api.tailscale.com/api/v2/tailnet/-/acl"
DEVICE_API="https://api.tailscale.com/api/v2/tailnet/-/devices"
PROXY="127.0.0.1:1070"
ROUTE="192.168.1.0/24"
PRINCIPAL="yzccdd@gmail.com"
NODE_NAME="ax3600-gw"

die() { echo "ERROR: $*" >&2; exit 1; }
ok()  { echo "OK: $*"; }

need_token() {
  [ -s "$TOKEN_FILE" ] || die "请先写入 token: echo -n 'tskey-api-xxx' > $TOKEN_FILE && chmod 600 $TOKEN_FILE"
  TOKEN=$(tr -d '\r\n ' < "$TOKEN_FILE")
  case "$TOKEN" in
    tskey-api-*) : ;;
    *) die "token 格式不对, 应以 tskey-api- 开头" ;;
  esac
}

curl_api() {
  curl -s --socks5-hostname "$PROXY" --max-time 45 \
    -H "Authorization: Bearer $TOKEN" "$@"
}

cmd_get() {
  need_token
  mkdir -p /root/backup
  echo "-> 读取当前 tailnet policy ..."
  curl_api "$API" > "$RAW"
  case "$(cat "$RAW")" in
    *'"message"'*) die "读取失败: $(cat "$RAW")" ;;
  esac
  cp "$RAW" "$BACKUP"
  ok "已备份到 $BACKUP ($(wc -c < "$BACKUP") bytes)"
  echo "--- 当前 policy ---"
  cat "$RAW"
  echo
}

cmd_apply() {
  need_token
  [ -s "$BACKUP" ] || die "请先运行: $0 get"

  # huJSON 文本合并: 检测 autoApprovers / route, 智能插入, 不破坏已有规则
  awk -v route="$ROUTE" -v princ="$PRINCIPAL" '
  {
    L[NR]=$0
    if ($0 ~ /"autoApprovers"[ \t]*:/) has_auto=1
    if (index($0,route)>0) has_route=1
  }
  END {
    if (has_route) {
      for(i=1;i<=NR;i++) print L[i]
      print "ALREADY" > "/tmp/ts-awk-status"
      exit
    }
    if (!has_auto) {
      for(i=1;i<=NR;i++) {
        print L[i]
        if (!done && L[i] ~ /^[[:space:]]*\{/) {
          print "  \"autoApprovers\": {"
          print "    \"routes\": {"
          print "      \"" route "\": [\"" princ "\"]"
          print "    }"
          print "  },"
          done=1
        }
      }
      print "INSERTED" > "/tmp/ts-awk-status"
      exit
    }
    # 已有 autoApprovers 但该 route 不同: 往 routes 对象里插入
    for(i=1;i<=NR;i++) {
      if (L[i] ~ /"autoApprovers"[ \t]*:/) in_auto=1
      if (in_auto && L[i] ~ /"routes"[ \t]*:/) {
        in_routes=1
        print L[i]
        if (L[i] ~ /\{/) {
          print "      \"" route "\": [\"" princ "\"],"
          inserted=1
        }
        continue
      }
      if (in_routes && !inserted && L[i] ~ /\{/) {
        print L[i]
        print "      \"" route "\": [\"" princ "\"],"
        inserted=1
        continue
      }
      print L[i]
    }
    print (inserted ? "INSERTED" : "FAILED") > "/tmp/ts-awk-status"
  }
  ' "$BACKUP" > "$WORK"

  STATUS=$(cat /tmp/ts-awk-status 2>/dev/null)
  if [ "$STATUS" = "ALREADY" ]; then
    ok "当前 policy 已包含 $ROUTE 的自动批准, 无需修改"
    return 0 2>/dev/null || exit 0
  fi
  [ "$STATUS" = "INSERTED" ] || die "合并失败(status=$STATUS), 未写入"
  [ -s "$WORK" ] || die "合并结果为空, 未写入"

  echo "--- 合并后的 policy ---"
  cat "$WORK"
  echo
  echo "-> 写入云端 ..."
  RESP=$(curl_api -X POST -H "Content-Type: application/json" --data-binary @"$WORK" "$API")
  echo "$RESP"
  case "$RESP" in
    *'"message"'*) die "写入失败: $RESP" ;;
    *) ok "自动批准已写死到云端 ACL" ;;
  esac
}

cmd_renew() {
  # 重新宣告路由以触发 autoApprovers (文档: 不追溯批准已待审的路由)
  # 注意: 新版 tailscale up 要求显式带上所有非默认参数, 否则报错拒绝。
  #       必须用 --reset 或完整列出 --accept-dns/--hostname 等当前非默认项。
  UP_FLAGS="--accept-dns=false --snat-subnet-routes=true --hostname=AX3600-GW"
  echo "-> 撤销当前路由宣告 ..."
  tailscale up $UP_FLAGS --advertise-routes= 2>&1
  sleep 4
  echo "-> 重新宣告 $ROUTE ..."
  tailscale up $UP_FLAGS --advertise-routes="$ROUTE" 2>&1
  ok "已重新宣告, 等待控制面自动批准(约几秒)"
  sleep 6
  tailscale status 2>&1 | head -6
}

cmd_verify() {
  need_token
  NODEID=$(tailscale status --json 2>/dev/null | grep -oE '"NodeID": [0-9]+' | head -1 | awk '{print $2}')
  [ -n "$NODEID" ] || die "取不到本机 NodeID"
  echo "-> 查询设备 $NODEID 的路由批准状态 ..."
  curl_api "https://api.tailscale.com/api/v2/device/$NODEID/routes"
  echo
  echo "说明: advertisedRoutes=已宣告, enabledRoutes=已批准生效"
  echo "      若 enabledRoutes 含 $ROUTE 即为自动批准成功。"
}

case "$1" in
  get)    cmd_get ;;
  apply)  cmd_apply ;;
  renew)  cmd_renew ;;
  verify) cmd_verify ;;
  all)    cmd_get; cmd_apply; cmd_renew; cmd_verify ;;
  *)      echo "用法: $0 {get|apply|renew|verify|all}" ;;
esac
