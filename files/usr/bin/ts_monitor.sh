#!/bin/sh
# Tailscale 掉线取证：记录 IPv6 地址/默认路由有效期、对端直连状态、ping 结果
# 由 cron 每分钟跑一次，日志留在 /root/ts_mon.log（不占 tmpfs，重启不丢）
#
# 2026-12-12 调整：对端从 egern 改成 egern-2。旧的 egern 节点已经离线多日，
# 原先每分钟都在写 "LOST: no reply"，把真正有用的掉线记录挤掉了；
# 现在对端 offline 时不 ping，只记 skip(offline)。
#
# 2026-12-23 调整：egern-2 已离线多日，改用当前在线的 win-cr34oegtbv1
# （100.104.250.92，本机所在 PC）。按 tailscale IP 匹配与探测，不依赖节点名
# （MagicDNS 已关闭，系统 resolver 不认 tailnet 名）。

L=/root/ts_mon.log
PEER="${TS_MON_PEER:-100.104.250.92}"

V6=$(ip -6 addr show br-lan 2>/dev/null | awk '/inet6 2/ {print $2; exit}')
[ -n "$V6" ] || V6="none"

DEF=$(ip -6 route show default 2>/dev/null | head -1)
GW=$(echo "$DEF" | awk '{for(i=1;i<=NF;i++) if($i=="via") print $(i+1)}')
EXP=$(echo "$DEF" | grep -o 'expires [0-9]*' | awk '{print $2}')
[ -n "$GW" ] || GW="none"
[ -n "$EXP" ] || EXP="-"

LINE=$(tailscale status 2>/dev/null | awk -v p="$PEER" '$1!="" && $1==p {print $4" "$5" "$6" "$7" "$8}')
[ -n "$LINE" ] || LINE="(peer-not-found)"

case "$LINE" in
	*offline*)
		P="skip(offline)"
		;;
	*)
		P=$(tailscale ping -c 1 --timeout 2s "$PEER" 2>&1 | tail -1 | tr -d '\r')
		case "$P" in
			*pong*) ;;
			*) P="LOST: $P" ;;
		esac
		;;
esac

printf '%s | v6=%s | gw=%s | ra_exp=%s | peer=%s | %s\n' \
	"$(date '+%F %T')" "$V6" "$GW" "$EXP" "$LINE" "$P" >> "$L"

# 只留最近 3000 行
if [ "$(wc -l < "$L")" -gt 3050 ]; then
	tail -n 3000 "$L" > "$L.new" && mv "$L.new" "$L"
fi