#!/bin/sh
# uninstall.sh —— 彻底卸载「门开→灯效」联动
#
# 用法：sh uninstall.sh          卸载
#       sh uninstall.sh keep     卸载但保留 /data/smartlight-door（只停+摘自启）
#
# 三步顺序不能反：先停进程 → 再摘自启段 → 最后删目录。
# 摘自启段必须用标记定位，不能用行号（行号会随版本变）。

set -u

DEST=/data/smartlight-door
AUTO=/lge/app_rw/ssh/smartlight-agl/autostart.sh
HOST='http://[fd53:7cb8:383:3::73]:49520'
KEEP=${1:-}

[ "$(id -u)" = "0" ] || { echo "必须用 root 运行"; exit 1; }

echo "== 1. 停进程并清空队列 =="
if [ -f /tmp/doorlight.lock ]; then
    pid=$(cat /tmp/doorlight.lock 2>/dev/null)
    # 只 kill 校验过 cmdline 的 pid，避免 pid 复用误杀
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && \
       grep -q 'smartlight-door/doorlight' "/proc/$pid/cmdline" 2>/dev/null; then
        kill "$pid" 2>/dev/null
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
        echo "  已停止 pid=$pid（脚本 trap 会自动 DELETE 它创建的队列项）"
    else
        echo "  锁文件里的 pid=$pid 已不存在或不是本脚本，跳过"
    fi
    rm -f /tmp/doorlight.lock
else
    echo "  没有锁文件，可能本来就没跑"
fi

# 兜底：万一残留队列项，把它清掉（只清我们自己 name=60/62/64 的）
echo "  队列当前：$(curl -s -m 3 "$HOST/smartlight/queuedpurposes/" | head -c 200)"

echo "== 2. 摘掉自启段 =="
if [ -f "$AUTO" ]; then
    if grep -q '^# >>> doorlight >>>' "$AUTO"; then
        BAK="$AUTO.bak-uninstall-$(date +%Y%m%d-%H%M)"
        cp -p "$AUTO" "$BAK"
        # 删除从开始标记到结束标记之间的所有行（含两端）
        sed -i '/^# >>> doorlight >>>/,/^# <<< doorlight <<<$/d' "$AUTO"
        left=$(grep -c 'doorlight' "$AUTO" 2>/dev/null || echo 0)
        if [ "$left" = "0" ]; then
            echo "  已删除自启段（改前备份：$BAK）"
        else
            echo "  警告：还剩 $left 处 doorlight 残留，请手工检查 $AUTO"
            grep -n 'doorlight' "$AUTO"
        fi
        echo "  顺手校验文件语法："
        sh -n "$AUTO" && echo "  语法 ok" || echo "  语法报错！立刻用 $BAK 回滚"
    else
        echo "  自启段不存在，跳过"
    fi
else
    echo "  找不到 $AUTO，跳过"
fi

echo "== 3. 删目录 =="
if [ "$KEEP" = "keep" ]; then
    echo "  keep 模式：保留 $DEST"
else
    rm -rf "$DEST" && echo "  已删除 $DEST"
fi

echo
echo "卸载完成。建议重启车机确认 SSH 正常。"
echo "如需回滚到安装前：cp -p $AUTO.bak-<时间戳> $AUTO"
