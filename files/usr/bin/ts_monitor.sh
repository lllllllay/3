#!/bin/sh
# Tailscale 掉线取证：记录 IPv6 地址/默认路由有效期、对端直连状态、ping 结果
# 由 cron 每分钟跑一次，日志留在 /root/ts_mon.log（不占 tmpfs，重启不丢）

L=/root/ts_mon.log
PEER="${TS_MON_PEER:-egern}"

V6=$(ip -6 addr show br-lan 2>/dev/null | awk '/inet6 2/ {print $2; exit}')
[ -n "$V6" ] || V6="none"

DEF=$(ip -6 route show default 2>/dev/null | head -1)
GW=$(echo "$DEF" | awk '{for(i=1;i<=NF;i++) if($i=="via") print $(i+1)}')
EXP=$(echo "$DEF" | grep -o 'expires [0-9]*' | awk '{print $2}')
[ -n "$GW" ] || GW="none"
[ -n "$EXP" ] || EXP="-"

LINE=$(tailscale status 2>/dev/null | awk -v p="$PEER" '$1!="" && $2==p {print $4" "$5" "$6" "$7" "$8}')
[ -n "$LINE" ] || LINE="(peer-not-found)"

P=$(tailscale ping -c 1 --timeout 2s "$PEER" 2>&1 | tail -1 | tr -d '\r')
case "$P" in
	*pong*) ;;
	*) P="LOST: $P" ;;
esac

printf '%s | v6=%s | gw=%s | ra_exp=%s | peer=%s | %s\n' \
	"$(date '+%F %T')" "$V6" "$GW" "$EXP" "$LINE" "$P" >> "$L"

# 只留最近 3000 行
if [ "$(wc -l < "$L")" -gt 3050 ]; then
	tail -n 3000 "$L" > "$L.new" && mv "$L.new" "$L"
fi