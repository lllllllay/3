#!/bin/sh
# 把 fe80::1 的邻居项钉到光猫当前的 MAC 上（光猫不应答 ND）。
# MAC 不再写死：从 192.168.1.1 的 IPv4 邻居表动态取，换光猫会自动适应。
GW=fe80::1
DEV=br-lan
UPV4=192.168.1.1

MAC=$(ip -4 neigh show $UPV4 dev $DEV 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="lladdr"){print $(i+1); exit}}')
[ -n "$MAC" ] || exit 0

CUR=$(ip -6 neigh show $GW dev $DEV 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="lladdr"){print $(i+1); exit}}')
[ "$CUR" = "$MAC" ] && exit 0

ip -6 neigh replace $GW lladdr $MAC dev $DEV nud permanent 2>/dev/null
logger -t ipv6_gw_pin "fe80::1 邻居已更新为 $MAC"
exit 0
