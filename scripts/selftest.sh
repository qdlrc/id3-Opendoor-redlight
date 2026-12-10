#!/bin/sh
# selftest.sh —— 一键体检（只读，不改任何东西，随时可跑）
#
# 用法：sh selftest.sh
# 检查项：服务可达性 / 灯效库 / 队列残留 / 部署文件完整性 / 自启段 / 实例唯一性 / 日志健康 / 真实CPU
#
# 注意：本脚本刻意不做全盘 grep（在车机上极贵，且断连后变孤儿烧CPU）。

HOST='http://[fd53:7cb8:383:3::73]:49520'
DOORS='http://[fd53:7cb8:383:3::73]:49525/vehicledynamics/doorsStatus/'
DEST=/data/smartlight-door
AUTO=/lge/app_rw/ssh/smartlight-agl/autostart.sh
EXPECT_SCRIPT='b0e382c47cfe5ffd89c0592c9d74ac0d'
EXPECT_AUTO='af93a799de4db74cf9133f60522b0f9b'
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "  [OK]   $*"; }
bad()  { FAIL=$((FAIL+1)); echo "  [FAIL] $*"; }
warn() { echo "  [WARN] $*"; }

echo "================ 车机联动体检 $(date +%H:%M:%S) ================"

echo "--- 1. 门状态服务 ---"
i=1
while [ "$i" -le 3 ]; do
    r=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' -m 2 -g "$DOORS")
    set -- $r
    if [ "$1" = "200" ]; then ok "第${i}次 HTTP 200  ${2}s"; else bad "第${i}次 HTTP $1"; fi
    i=$((i + 1))
done
echo "  当前门状态：$(curl -s -m 2 -g "$DOORS" | sed 's/},{/}\n{/g' | grep -o '"name":"[A-Za-z]*","isOpen":[a-z]*' | tr '\n' ' ')"

echo "--- 2. 灯光服务 ---"
b=$(curl -s -m 3 "$HOST/smartlight/")
case "$b" in
    *ready*) ok "smartlightState=ready  $(printf '%s' "$b" | grep -o '"brightness":[0-9]*')" ;;
    *)       bad "smartlight 异常：$(printf '%s' "$b" | head -c 100)" ;;
esac
n=$(curl -s -m 3 -g "$HOST/smartlight/purposes/?\$limit=1&\$offset=0" | grep -o '"total":[0-9]*' | head -1)
[ "$n" = '"total":58' ] && ok "灯效库 $n" || warn "灯效库 $n（固件不同可能不是58，UUID 需重查）"

echo "--- 3. 队列残留 ---"
q=$(curl -s -m 3 "$HOST/smartlight/queuedpurposes/")
cnt=$(printf '%s' "$q" | grep -o '"name"' | wc -l)
if [ "$cnt" = "0" ]; then
    ok "队列为空 {\"data\":[],\"status\":\"ok\"}"
else
    warn "队列有 $cnt 项：$(printf '%s' "$q" | head -c 240)"
    echo "         其中由本方案创建的 name=60/62/64 项应随门关闭被删除"
fi

echo "--- 4. 部署文件完整性 ---"
if [ -f "$DEST/doorlight.sh" ]; then
    m=$(md5sum "$DEST/doorlight.sh" | awk '{print $1}')
    [ "$m" = "$EXPECT_SCRIPT" ] && ok "doorlight.sh md5 $m" || warn "doorlight.sh md5 $m（与已知生产版不同，可能你自己改过）"
    [ -x "$DEST/doorlight.sh" ] && ok "可执行位正常" || bad "缺少可执行位（chmod +x）"
else
    bad "缺少 $DEST/doorlight.sh"
fi
if [ -f "$AUTO" ]; then
    if grep -q '^# >>> doorlight >>>' "$AUTO"; then ok "自启段存在"; else bad "自启段不存在（重启后不会自动运行）"; fi
    m=$(md5sum "$AUTO" | awk '{print $1}')
    [ "$m" = "$EXPECT_AUTO" ] && ok "autostart.sh md5 与已验收版本一致" || warn "autostart.sh md5 $m（与参考值不同，如果只是追加位置差异可忽略）"
    sh -n "$AUTO" && ok "autostart.sh 语法 ok" || bad "autostart.sh 语法错误！"
else
    bad "找不到 $AUTO"
fi

echo "--- 5. 实例唯一性 ---"
if [ -f /tmp/doorlight.lock ]; then
    pid=$(cat /tmp/doorlight.lock 2>/dev/null)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        cm=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
        case "$cm" in
            *smartlight-door/doorlight*) ok "pid=$pid 存活且 cmdline 匹配：$cm" ;;
            *) bad "pid=$pid 存活但不是本脚本（pid 被复用？）：$cm" ;;
        esac
        et=$(ps -o etime= -p "$pid" 2>/dev/null | tr -d ' ')
        echo "         已运行 $et"
    else
        bad "锁文件指向 pid=$pid，但进程不存在（残留锁）"
    fi
else
    bad "没有 /tmp/doorlight.lock（进程未运行）"
fi
# 真实实例数：按确切 cmdline 匹配，不用 grep 字面量（会匹配到执行本命令的 shell 自身）
real=$(ps -eo args --no-headers 2>/dev/null | awk '$1=="sh" && $2=="/data/smartlight-door/doorlight.sh"' | wc -l)
[ "$real" = "1" ] && ok "实例数 = 1" || warn "实例数 = $real（>1 说明有重复启动）"

echo "--- 6. 日志健康 ---"
if [ -f "$DEST/doorlight.log" ]; then
    echo "  最后 5 行："
    tail -5 "$DEST/doorlight.log" | sed 's/^/    /'
    e=$(grep -c 'read error' "$DEST/doorlight.log" 2>/dev/null || echo 0)
    f=$(grep -c 'FAIL' "$DEST/doorlight.log" 2>/dev/null || echo 0)
    [ "$e" = "0" ] && ok "无 read error（读门通道健康）" || warn "有 $e 次 read error（检查读门频率是否 >1 次/秒）"
    [ "$f" = "0" ] && ok "无 POST FAIL" || warn "有 $f 次 POST FAIL（看是否 400：purpose 用了绝对URL）"
    sz=$(wc -c < "$DEST/doorlight.log")
    echo "         日志大小 $sz 字节（超 1048576 会轮转为 .old）"
else
    warn "还没有日志文件"
fi

echo "--- 7. 负载与CPU（别被 loadavg 骗） ---"
echo "  loadavg: $(cat /proc/loadavg)"
r=$(ps -eo stat --no-headers | grep -c '^R')
echo "  R态进程数: $r   （1~3 属正常；loadavg 高但 R 少 = 数字失真）"
a=$(awk '/^cpu /{t=0; for(i=2;i<=NF;i++) t+=$i; print t, $5+$6}' /proc/stat)
sleep 2
b2=$(awk '/^cpu /{t=0; for(i=2;i<=NF;i++) t+=$i; print t, $5+$6}' /proc/stat)
set -- $a; t1=$1; i1=$2
set -- $b2; t2=$1; i2=$2
dt=$((t2 - t1)); di=$((i2 - i1))
[ "$dt" -gt 0 ] && echo "  2秒采样 idle: $((100 * di / dt))%  （>60% 说明机器不忙）"
if [ -f /tmp/doorlight.lock ]; then
    pid=$(cat /tmp/doorlight.lock 2>/dev/null)
    [ -n "$pid" ] && echo "  本方案累计CPU: $(ps -o time= -p "$pid" 2>/dev/null | tr -d ' ')（正常应 <5秒/小时）"
fi

echo "================ 结果：通过 $PASS 项，失败 $FAIL 项 ================"
[ "$FAIL" = "0" ] && exit 0 || exit 1
