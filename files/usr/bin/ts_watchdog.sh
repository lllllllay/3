#!/bin/sh
# 手机（egern）换了 IPv6 地址后，tailscaled 偶尔会卡在旧端点：
# 表现为 status 显示 relay "sfo"，但 ping 完全不通、tailscale0 零流量。
# 这里在「对端非离线但连续 ping 不通」时重启 tailscaled，30 分钟内最多一次。

PEER="${TS_WD_PEER:-egern}"
LOG=/root/ts_wd.log
CNT=/tmp/ts_wd_fail
LAST=/tmp/ts_wd_last
COOLDOWN=1800
THRESHOLD=3

now=$(date +%s)
last=$(cat "$LAST" 2>/dev/null || echo 0)
fails=$(cat "$CNT" 2>/dev/null || echo 0)

# 对端明确离线，不折腾
line=$(tailscale status 2>/dev/null | awk -v p="$PEER" '$2==p')
[ -z "$line" ] && exit 0
case "$line" in
	*offline*) echo 0 > "$CNT"; exit 0 ;;
esac

if tailscale ping -c 1 --timeout 3s "$PEER" 2>&1 | grep -q pong; then
	[ "$fails" != "0" ] && echo 0 > "$CNT"
	exit 0
fi

fails=$((fails + 1))
echo "$fails" > "$CNT"
[ "$fails" -lt "$THRESHOLD" ] && exit 0

if [ $((now - last)) -lt "$COOLDOWN" ]; then
	exit 0
fi

echo "[$(date '+%F %T')] 连续 $fails 次 ping 不通，重启 tailscaled（旧端点卡死）" >> "$LOG"
echo "$now" > "$LAST"
echo 0 > "$CNT"
/etc/init.d/tailscale restart >/dev/null 2>&1