# -*- coding: utf-8 -*-
"""
刷新 rtp2httpd 的合并频道表：本地组播台 + 远程港台源。

为什么要跑在 PC 上：远程源 php.946985.filegear-sg.me 及其 CDN 在家宽上直连
一律被重置/超时（IPv4、IPv6 都试过），只有经过代理才拉得到。路由器上没有代理，
所以由本机拉取后再合并下发。

用法（Windows，本机已装 python + paramiko）：
    python scripts\\sync-iptv.py

流程：拉远程 -> 与设备上的 iptv.m3u 合并 -> 写 /etc/rtp2httpd.d/combined.m3u
      -> 重启 rtp2httpd -> 打印统计
"""
import sys
import time
import urllib.request

import paramiko

HOST = "192.168.1.121"
USER = "root"
KEY = r"C:\Users\cc\.ssh\id_ax3600"

REMOTE_M3U = "http://php.946985.filegear-sg.me/jackTV.m3u"
UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
LOCAL_ON_ROUTER = "/etc/rtp2httpd.d/iptv.m3u"
TARGET_ON_ROUTER = "/etc/rtp2httpd.d/combined.m3u"


def connect():
    for i in range(10):
        try:
            c = paramiko.SSHClient()
            c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
            k = paramiko.Ed25519Key.from_private_key_file(KEY)
            c.connect(HOST, username=USER, pkey=k, timeout=25,
                      banner_timeout=30, auth_timeout=30,
                      allow_agent=False, look_for_keys=False)
            return c
        except Exception as e:
            print("连接重试 %d: %s" % (i + 1, e))
            time.sleep(3)
    return None


def run(c, cmd, t=90):
    _, out, err = c.exec_command(cmd, timeout=t)
    return (out.read().decode("utf-8", "ignore")
            + err.read().decode("utf-8", "ignore")).strip()


def fetch_remote():
    req = urllib.request.Request(REMOTE_M3U, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=30) as resp:
        raw = resp.read()
    text = raw.decode("utf-8", "ignore").replace("\r\n", "\n")
    if "#EXTM3U" not in text[:200]:
        raise RuntimeError("远程返回的不是 m3u：%r" % text[:120])
    return text


def parse_blocks(text):
    """按 EXTINF 分块，块内保留 #KODIPROP 等标签，块尾必须是 URL。"""
    blocks, buf = [], []
    for line in text.split("\n"):
        s = line.strip()
        if not s:
            continue
        if s.startswith("#EXTM3U") or s.startswith("#EXT-X-"):
            continue
        if s.startswith("#EXTINF"):
            if buf:
                blocks.append(buf)
            buf = [line]
            continue
        if buf:
            buf.append(line)
            if s.startswith(("http://", "https://", "rtmp://", "rtsp://")):
                blocks.append(buf)
                buf = []
    if buf:
        blocks.append(buf)
    return [b for b in blocks
            if b[-1].strip().startswith(("http://", "https://", "rtmp://", "rtsp://"))]


def main():
    print("1/4 拉远程频道表 ...")
    remote_text = fetch_remote()
    remote_blocks = parse_blocks(remote_text)
    print("    远程有效条目 %d" % len(remote_blocks))

    print("2/4 连接路由器 ...")
    c = connect()
    if not c:
        print("连不上路由器，退出")
        return 2

    local_text = run(c, "cat %s" % LOCAL_ON_ROUTER)
    if "#EXTM3U" not in local_text[:200]:
        print("设备上的 iptv.m3u 读取失败，退出")
        c.close()
        return 2
    local_lines = [l for l in local_text.replace("\r\n", "\n").split("\n") if l.strip()]
    local_body = [l for l in local_lines if not l.startswith("#EXTM3U")]

    out = ['#EXTM3U name="AX3600 IPTV (本地组播 + 港台)"']
    out += local_body
    for b in remote_blocks:
        out += b
    payload = ("\n".join(out) + "\n").encode("utf-8")

    print("3/4 上传合并表 ...")
    stdin, _, err = c.exec_command("cat > %s" % TARGET_ON_ROUTER, timeout=90)
    stdin.write(payload)
    stdin.channel.shutdown_write()
    err.read()

    print("4/4 重启 rtp2httpd ...")
    run(c, "/etc/init.d/rtp2httpd restart >/dev/null 2>&1; sleep 3")

    stat = run(c, "grep -c '^rtp://' %s; grep -cE '^https?://' %s; wc -l %s"
               % (TARGET_ON_ROUTER, TARGET_ON_ROUTER, TARGET_ON_ROUTER))
    nums = stat.split("\n")
    print("\n完成：")
    print("  本地组播 %s 台" % nums[0])
    print("  港台 http %s 个" % nums[1])
    print("  合并文件 %s" % nums[2].strip() if len(nums) > 2 else "")
    print("  播放列表 http://%s:5140/playlist.m3u" % HOST)
    c.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())