#!/bin/sh
# 网络健康看护（2026-12-11 从设备 /root/wm.sh 收编入库；2026-12-22 多端点+连续失败抓包）
#
# 每 5 秒采一次：到光猫的连通性、AGH(:53) 解析、光猫 DNS 解析、外网可达性、在线客户端数。
# 外网探测走多个国内端点任一可达即判通，避免单一 204 端点偶发超时误报；
# 连续 3 次（约 15 秒）整体异常才抓包，单次抖动只记日志不取证。
# 日志写 /tmp 内存盘（2026-12-23，避免每 5 秒写 overlay 磨损）；按行轮转，
# 超过 3050 行只留尾部 3000 行。代价：重启后看护日志清空；pcap 最多留 10 个。
#
# 为什么不用 procd：它只是观察者，自己崩了不该拖累系统，交给 cron 每 5 分钟拉活即可。
# 原来放在 /root（刷机会丢），现在随固件走。

L=/tmp/wm.log
PIDFILE=/root/wm.pid
echo $$ > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT INT TERM
[ -f $L ] || : > $L
BAD=0
while :; do
  T=$(date '+%m-%d %H:%M:%S')
  ping -c2 -W2 192.168.1.1 >/dev/null 2>&1 && G=ok || G=FAIL
  nslookup www.baidu.com 127.0.0.1 >/dev/null 2>&1 && A=ok || A=FAIL
  nslookup www.baidu.com 192.168.1.1 >/dev/null 2>&1 && B=ok || B=FAIL

  # 多端点探测：任一返回 200/204/301/302 即视为外网可达
  net_ok=0; net_code="-"
  for u in \
    http://connect.rom.miui.com/generate_204 \
    http://www.baidu.com/ \
    http://www.qq.com/ ; do
    c=$(curl -s -m 4 -o /dev/null -w '%{http_code}' "$u" 2>/dev/null)
    case "$c" in
      200|204|301|302) net_ok=1; net_code="$c"; break ;;
      *) net_code="$c" ;;
    esac
  done
  [ "$net_ok" = "1" ] && N=ok || N="FAIL-$net_code"

  S5=$(iw dev phy1-ap0 station dump 2>/dev/null | grep -c '^Station')
  S2=$(iw dev phy2-ap0 station dump 2>/dev/null | grep -c '^Station')
  R=$((S5+S2))

  if [ "$G$A$B" = "okokok" ] && [ "$N" = "ok" ]; then
    BAD=0
    echo "$T gw=$G agh=$A gwdns=$B net=$N sta=$R" >> $L
  else
    BAD=$((BAD+1))
    echo "$T gw=$G agh=$A gwdns=$B net=$N sta=$R bad=$BAD | ct=$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null) mem=$(free -m | awk '/Mem:/{print $3}')M" >> $L
    # 连续 3 次异常才抓包；同一时刻只留一个抓包进程，/tmp 是内存盘，pcap 最多留 10 个
    if [ "$BAD" -ge 3 ] && ! pidof tcpdump >/dev/null 2>&1; then
      TS=$(date +%H%M%S)
      tcpdump -i br-lan -c 60 -w /tmp/out_$TS.pcap 2>/dev/null &
      ls -t /tmp/out_*.pcap 2>/dev/null | tail -n +11 | while read -r f; do rm -f "$f"; done
    fi
  fi

  # 日志轮转：超过 3050 行只留尾部 3000 行（/root 在 overlay，避免无限增长）
  if [ "$(wc -l < "$L")" -gt 3050 ]; then
    tail -n 3000 "$L" > "$L.new" && mv "$L.new" "$L"
  fi
  sleep 5
done
