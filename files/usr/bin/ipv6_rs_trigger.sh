#!/bin/sh
# IPv6 兜底脚本（每 2 分钟）
# 场景：上游主路由重启/前缀变化后，br-lan 的默认路由或邻居条目可能丢失，
#       表现为路由有 IPv6 地址但上不了网。这里只做最小的补回动作，不重启接口。

GW="fe80::1"
DEV="br-lan"

# 默认路由丢了就补回
if ! ip -6 route show default 2>/dev/null | grep -q "via $GW"; then
	ip -6 route add default via $GW dev $DEV 2>/dev/null
	logger -t ipv6_rs_trigger "补回 IPv6 默认路由 via $GW"
fi

# 邻居表里网关是 FAILED/INCOMPLETE 就清掉，让内核重新解析
if ip -6 neigh show dev $DEV 2>/dev/null | grep -q "^$GW.*\(FAILED\|INCOMPLETE\)"; then
	/usr/bin/ipv6_gw_pin.sh
fi

exit 0
