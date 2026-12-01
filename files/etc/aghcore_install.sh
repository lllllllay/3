#!/bin/sh
# 刷机后自动补装 AdGuard Home 内核（内核不进备份，靠这里补）
# 跟随插件 uci 的 channel / binpath / config；beta 通道走 GitHub 预发布 tag 或官方 beta 源

BIN=$(uci -q get adguardhome_lite.main.binpath)
[ -n "$BIN" ] || BIN=/usr/bin/AdGuardHome/AdGuardHome
CFG=$(uci -q get adguardhome_lite.main.config)
[ -n "$CFG" ] || CFG=/etc/AdGuardHome.yaml
CH=$(uci -q get adguardhome_lite.main.channel)
[ -n "$CH" ] || CH=stable
LOG=/tmp/aghcore_install.log

if [ "$AGH_DRYRUN" != "1" ]; then
    [ -x "$BIN" ] && exit 0
fi

ARCH=arm64
GH=https://github.com/AdguardTeam/AdGuardHome
PROXY=https://gh-proxy.com
STATIC=https://static.adguard.com/adguardhome

echo "[$(date '+%F %T')] 内核缺失 channel=$CH bin=$BIN cfg=$CFG" >> "$LOG"

urls=""
if [ "$CH" = "beta" ]; then
    tag=""
    for a in "$GH/releases.atom" "$PROXY/$GH/releases.atom"; do
        curl -L --max-time 30 -sS "$a" -o /tmp/agh_feed.xml 2>/dev/null || continue
        tag=$(grep -o 'releases/tag/[^"]*' /tmp/agh_feed.xml 2>/dev/null | sed 's#.*/tag/##' | grep -m1 -E -- '-b\.')
        [ -n "$tag" ] && break
    done
    rm -f /tmp/agh_feed.xml
    if [ -n "$tag" ]; then
        echo "[$(date '+%F %T')] 预发布 tag: $tag" >> "$LOG"
        urls="$PROXY/$GH/releases/download/$tag/AdGuardHome_linux_${ARCH}.tar.gz $GH/releases/download/$tag/AdGuardHome_linux_${ARCH}.tar.gz"
    fi
    urls="$urls $STATIC/beta/AdGuardHome_linux_${ARCH}.tar.gz $PROXY/$STATIC/beta/AdGuardHome_linux_${ARCH}.tar.gz"
else
    urls="$PROXY/$GH/releases/latest/download/AdGuardHome_linux_${ARCH}.tar.gz $STATIC/release/AdGuardHome_linux_${ARCH}.tar.gz $GH/releases/latest/download/AdGuardHome_linux_${ARCH}.tar.gz"
fi

if [ "$AGH_DRYRUN" = "1" ]; then
    echo "channel=$CH"; echo "binpath=$BIN"; echo "config=$CFG"
    for u in $urls; do echo "url: $u"; done
    exit 0
fi

# 确保 cron 里有一条 5 分钟重试任务（成功后脚本自己会删掉）
if ! grep -q aghcore_install /etc/crontabs/root 2>/dev/null; then
    echo '*/5 * * * * /etc/aghcore_install.sh >/dev/null 2>&1' >> /etc/crontabs/root
    /etc/init.d/cron restart >/dev/null 2>&1
    echo "[$(date '+%F %T')] 已挂上 5 分钟重试" >> "$LOG"
fi

dl() {
    for u in $urls; do
        echo "[$(date '+%F %T')] 尝试 $u" >> "$LOG"
        if curl -L --max-time 240 -sS -o /tmp/agh.tar.gz "$u" 2>>"$LOG"; then
            if tar -tzf /tmp/agh.tar.gz 2>/dev/null | grep -q 'AdGuardHome/AdGuardHome'; then
                return 0
            fi
        fi
        rm -f /tmp/agh.tar.gz
    done
    return 1
}

ok=0
# 等网络（最多约 60 秒），刚刷完机时网络可能还没起来
i=0
while [ $i -lt 20 ]; do
    ping -c1 -W2 223.5.5.5 >/dev/null 2>&1 && break
    i=$((i+1)); sleep 3
done
dl && ok=1
if [ $ok -eq 0 ]; then
    echo "[$(date '+%F %T')] 直连失败，临时切公网 DNS 重试" >> "$LOG"
    cp -f /etc/resolv.conf /tmp/resolv.conf.aghbak 2>/dev/null
    printf 'nameserver 223.5.5.5\nnameserver 119.29.29.29\n' > /etc/resolv.conf
    sleep 2
    dl && ok=1
    cp -f /tmp/resolv.conf.aghbak /etc/resolv.conf 2>/dev/null
fi

if [ $ok -ne 1 ]; then
    echo "[$(date '+%F %T')] 下载失败，等 cron 重试" >> "$LOG"
    exit 1
fi

rm -rf /tmp/agh-x; mkdir -p /tmp/agh-x
tar -xzf /tmp/agh.tar.gz -C /tmp/agh-x || exit 1
newb=/tmp/agh-x/AdGuardHome/AdGuardHome
[ -f "$newb" ] || exit 1
chmod 755 "$newb"

newver=$("$newb" --version 2>/dev/null | head -1)
[ -n "$newver" ] || { echo "[$(date '+%F %T')] 新内核跑不起来，放弃" >> "$LOG"; exit 1; }
echo "[$(date '+%F %T')] 候选内核: $newver" >> "$LOG"

if [ -s "$CFG" ]; then
    if ! "$newb" --check-config -c "$CFG" >/tmp/agh_check.log 2>&1; then
        echo "[$(date '+%F %T')] 现有配置过不了新内核校验，放弃：" >> "$LOG"
        cat /tmp/agh_check.log >> "$LOG" 2>/dev/null
        exit 1
    fi
fi

mkdir -p "$(dirname "$BIN")"
[ -f "$BIN" ] && cp -f "$BIN" "$BIN.bak" 2>/dev/null
cp -f "$newb" "$BIN" && chmod 755 "$BIN" || exit 1
echo "[$(date '+%F %T')] 内核已替换，正在启动" >> "$LOG"
/etc/init.d/adguardhome_lite restart >> "$LOG" 2>&1
sleep 8

if pgrep -f "$BIN" >/dev/null 2>&1; then
    rm -f "$BIN.bak"
    sed -i '/aghcore_install/d' /etc/crontabs/root 2>/dev/null
    /etc/init.d/cron restart >/dev/null 2>&1
    echo "[$(date '+%F %T')] 完成，内核 $newver 已运行" >> "$LOG"
    exit 0
fi

echo "[$(date '+%F %T')] 新内核没起来，回滚" >> "$LOG"
if [ -f "$BIN.bak" ]; then
    cp -f "$BIN.bak" "$BIN"
    /etc/init.d/adguardhome_lite restart >> "$LOG" 2>&1
fi
exit 1
