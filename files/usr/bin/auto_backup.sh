#!/bin/sh
# 每周日 04:00 备份系统配置，只保留最近 4 份
# 2026-11-10 修订：排除可重下的大文件；BusyBox tar 用 -X 清单
# 2026-11-25 修订：AGH 数据目录迁到插件规范的 /etc/AdGuardHome，同步排除路径
# 2026-12-11 修订：passwall 已卸载，从打包/排除清单移除（缺失路径曾导致 BusyBox tar 整体失败）
# 2026-12-22 修订：补入 SideStore 回环脚本与 nft 规则
DEST=/root/backup
STAMP=$(date +%Y%m%d)
EXCL=/tmp/backup-excl.list
mkdir -p "$DEST"

cat > "$EXCL" <<'LIST'
etc/AdGuardHome/data
etc/AdGuardHome/work
etc/adguardhome/data
etc/adguardhome/work
LIST

cd / || exit 1

if ! tar -czf "$DEST/config-$STAMP.tar.gz" -X "$EXCL" \
	etc/config etc/passwd etc/shadow etc/crontabs etc/rc.local \
	etc/dropbear etc/smartdns etc/AdGuardHome.yaml etc/AdGuardHome \
	etc/sysctl.conf \
	etc/sidestore-loopback.sh etc/sidestore-loopback.nft
then
	logger -t auto_backup "备份失败：tar 返回非 0"
	rm -f "$DEST/config-$STAMP.tar.gz"
	exit 1
fi

SIZE=$(ls -l "$DEST/config-$STAMP.tar.gz" | awk '{print $5}')
logger -t auto_backup "配置已备份到 $DEST/config-$STAMP.tar.gz (${SIZE} bytes)"

if [ "$SIZE" -gt 20971520 ]; then
	logger -t auto_backup "警告：备份体积 ${SIZE} 异常偏大，检查排除清单"
fi

ls -1t "$DEST"/config-*.tar.gz 2>/dev/null | tail -n +5 | while read -r f; do
	rm -f "$f"
done

find "$DEST" -name 'config-*.tar.gz' -mtime +30 -delete 2>/dev/null

exit 0
