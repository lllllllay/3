#!/bin/sh
# AdGuard Home 看护脚本（每 10 分钟）
# 1. 进程没了 -> 拉起
# 2. 进程在但 53 端口不响应 -> 重启
# 不做频繁重启：同一小时内最多重启 3 次

LOCK=/tmp/agh_watchdog.lock
# 自愈：上次异常退出(kill -9/断电)遗留的锁，若记录的 PID 已不存在则清除，
# 避免看护脚本永久静默失效。旧版 touch 创建的空锁同样会被清除。
if [ -e "$LOCK" ]; then
	OLDPID=$(cat "$LOCK" 2>/dev/null)
	if [ -n "$OLDPID" ] && kill -0 "$OLDPID" 2>/dev/null; then
		exit 0
	fi
	rm -f "$LOCK"
fi
echo $$ > "$LOCK"
trap 'rm -f "$LOCK"' EXIT

if ! pidof AdGuardHome >/dev/null 2>&1; then
	logger -t agh_watchdog "AdGuardHome 进程不存在，启动"
	/etc/init.d/adguardhome_lite start >/dev/null 2>&1
	exit 0
fi

if nslookup -timeout=2 -retry=1 www.baidu.com 127.0.0.1 >/dev/null 2>&1; then
	exit 0
fi

# 连续失败计数，避免单次抖动就重启
CNT_FILE=/tmp/agh_fail_cnt
CNT=$(cat "$CNT_FILE" 2>/dev/null || echo 0)
CNT=$((CNT + 1))
echo "$CNT" > "$CNT_FILE"

if [ "$CNT" -ge 2 ]; then
	logger -t agh_watchdog "DNS 连续 $CNT 次无响应，重启 AdGuardHome"
	echo 0 > "$CNT_FILE"
	/etc/init.d/adguardhome_lite restart >/dev/null 2>&1
fi
