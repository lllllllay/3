#!/bin/sh
# 网络健康看护（2026-12-11 从设备 /root/wm.sh 收编入库）
#
# 每 5 秒采一次：到光猫的连通性、AGH(:53) 解析、光猫 DNS 解析、外网 204、在线客户端数。
# 全部正常只记一行短日志，且日志超过 200KB 就不再追加（防止写满 overlay）；
# 任意一项异常时额外记 conntrack 用量与已用内存，并抓 60 个包留证。
#
# 为什么不用 procd：它只是观察者，自己崩了不该拖累系统，交给 cron 每 5 分钟拉活即可。
# 原来放在 /root（刷机会丢），现在随固件走。

L=/root/wm.log
PIDFILE=/root/wm.pid
echo $$ > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT INT TERM
[ -f $L ] || : > $L
while :; do
  T=$(date '+%m-%d %H:%M:%S')
  ping -c1 -W1 192.168.1.1 >/dev/null 2>&1 && G=ok || G=FAIL
  nslookup www.baidu.com 127.0.0.1 >/dev/null 2>&1 && A=ok || A=FAIL
  nslookup www.baidu.com 192.168.1.1 >/dev/null 2>&1 && B=ok || B=FAIL
  C=$(curl -s -m 4 -o /dev/null -w '%{http_code}' http://connect.rom.miui.com/generate_204 2>/dev/null)
  [ "$C" = "204" ] && N=ok || N="FAIL-$C"
  S5=$(iw dev phy1-ap0 station dump 2>/dev/null | grep -c '^Station')
  S2=$(iw dev phy2-ap0 station dump 2>/dev/null | grep -c '^Station')
  R=$((S5+S2))
  if [ "$G$A$B" = "okokok" ] && [ "$N" = "ok" ]; then
    [ $(wc -c < $L) -lt 200000 ] && echo "$T gw=$G agh=$A gwdns=$B net=$N sta=$R" >> $L
  else
    TS=$(date +%H%M%S)
    echo "$T gw=$G agh=$A gwdns=$B net=$N sta=$R | ct=$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null) mem=$(free -m | awk '/Mem:/{print $3}')M" >> $L
    # 同一时刻只留一个抓包进程，并且 /tmp 是内存盘，pcap 最多留 10 个
    if ! pidof tcpdump >/dev/null 2>&1; then
      tcpdump -i br-lan -c 60 -w /tmp/out_$TS.pcap 2>/dev/null &
      ls -t /tmp/out_*.pcap 2>/dev/null | tail -n +11 | while read -r f; do rm -f "$f"; done
    fi
  fi
  sleep 5
done