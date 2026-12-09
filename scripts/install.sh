#!/bin/sh
# install.sh —— 在车机上安装「门开→灯效」联动（幂等，可重复执行）
#
# 用法：把 doorlight.sh / doorlight-autostart-block.txt / install.sh 三个文件
#       放进车机同一个目录，然后 sh install.sh
#
# 做的事情：
#   1. 检查两个车载服务是否可达
#   2. 部署 doorlight.sh 到 /data/smartlight-door/
#   3. 备份 autostart.sh，并追加自启段（已存在则跳过）
#   4. 立即拉起进程（不用重启车机）
#   5. 打印验证清单
#
# 不会做的事：不修改任何既有文件的内容（只在末尾追加），不碰 SSH 配置。

set -u

DIR=$(cd "$(dirname "$0")" && pwd)
DEST=/data/smartlight-door
AUTO=/lge/app_rw/ssh/smartlight-agl/autostart.sh
HOST='http://[fd53:7cb8:383:3::73]:49520'
DOORS='http://[fd53:7cb8:383:3::73]:49525/vehicledynamics/doorsStatus/'
MARK='# >>> doorlight >>>'

echo "== 0. 权限检查 =="
[ "$(id -u)" = "0" ] || { echo "  必须用 root 运行"; exit 1; }
echo "  root ok"

echo "== 1. 服务探活 =="
for f in doorlight.sh doorlight-autostart-block.txt; do
    [ -f "$DIR/$f" ] || { echo "  缺少文件 $f（应与 install.sh 同目录）"; exit 1; }
done
code=$(curl -s -o /dev/null -w '%{http_code}' -m 3 -g "$DOORS")
[ "$code" = "200" ] || { echo "  doorsStatus 不可达（HTTP $code），车机可能未启动完成"; exit 1; }
echo "  doorsStatus HTTP $code"
body=$(curl -s -m 3 "$HOST/smartlight/")
case "$body" in
    *ready*) echo "  smartlight ready" ;;
    *) echo "  smartlight 状态异常：$(printf '%s' "$body" | head -c 120)"; exit 1 ;;
esac

echo "== 2. 部署脚本 =="
mkdir -p "$DEST" || exit 1
cp -f "$DIR/doorlight.sh" "$DEST/doorlight.sh" || exit 1
chmod +x "$DEST/doorlight.sh"
echo "  $DEST/doorlight.sh"
echo "  md5 $(md5sum "$DEST/doorlight.sh" | awk '{print $1}')"

echo "== 3. 挂开机自启 =="
[ -f "$AUTO" ] || { echo "  找不到 $AUTO"; exit 1; }
if grep -q "^$MARK" "$AUTO" 2>/dev/null; then
    echo "  自启段已存在，跳过追加（如需重装先跑 uninstall.sh）"
else
    BAK="$AUTO.bak-$(date +%Y%m%d-%H%M)"
    cp -p "$AUTO" "$BAK" || exit 1
    md5sum "$AUTO" | awk '{print $1}' > "$DEST/md5-before.txt"
    cat "$DIR/doorlight-autostart-block.txt" >> "$AUTO" || exit 1
    printf '\n' >> "$AUTO"
    echo "  已备份到 $BAK"
    echo "  已追加自启段，新 md5 $(md5sum "$AUTO" | awk '{print $1}')"
fi

echo "== 4. 拉起进程 =="
if [ -f /tmp/doorlight.lock ]; then
    op=$(cat /tmp/doorlight.lock 2>/dev/null)
    if [ -n "$op" ] && kill -0 "$op" 2>/dev/null && \
       grep -q 'smartlight-door/doorlight' "/proc/$op/cmdline" 2>/dev/null; then
        echo "  已在运行 pid=$op，先停掉再启动"
        kill "$op" 2>/dev/null
        i=0
        while kill -0 "$op" 2>/dev/null && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
    fi
    rm -f /tmp/doorlight.lock
fi
setsid sh "$DEST/doorlight.sh" live 0 </dev/null >/dev/null 2>&1 &
sleep 2

echo "== 5. 验证 =="
pid=$(cat /tmp/doorlight.lock 2>/dev/null)
if [ -n "${pid:-}" ] && kill -0 "$pid" 2>/dev/null; then
    echo "  进程 pid=$pid 运行中"
else
    echo "  进程未起来！看日志：$DEST/doorlight.log"
    exit 1
fi
echo "  日志末行：$(tail -1 "$DEST/doorlight.log" 2>/dev/null)"
echo
echo "完成。现在去开一扇门，然后 tail -f $DEST/doorlight.log 看反应。"
echo "重启后请按教程 9.2 节做四项核对。"
