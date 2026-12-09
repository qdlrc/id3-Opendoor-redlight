#!/bin/sh
# 门开 -> 灯效 联动（生产版 v4.0）
#
# 数据源：GET /vehicledynamics/doorsStatus/  （1 req/s，实测上限，更快会导致中控屏/小仪表屏闪）
# 规则：全关=灭，仅左=左红(60)，仅右=右红(62)，双侧都开=中红(64)
# 特性：只在门状态发生变化时发一次请求；门开着不动时一个请求都不发。
#      所以不存在周期性刷新，不会引起屏幕闪烁。
# 用法：doorlight.sh [live|sim] [运行秒数，0=永久运行]
#
# 安全约定：只读门状态；只增删自己创建的那条队列项；不触碰任何既有文件。

set -u

HOST='http://[fd53:7cb8:383:3::73]:49520'
SM="$HOST/smartlight/"
DOORS='http://[fd53:7cb8:383:3::73]:49525/vehicledynamics/doorsStatus/'

P_LEFT='/smartlight/purposes/b71063bf-ca21-5481-a41a-a7f02c175adb'   # 60  LGW 左红
P_RIGHT='/smartlight/purposes/def37efe-ef9a-5bf8-a54c-a2ccdb043e0b'  # 62  LGW 右红
P_MID='/smartlight/purposes/dc8c29b9-6536-54e0-93ad-fdfe888da798'    # 64  LGW 中红

BASE_DIR=/data/smartlight-door
LOG="$BASE_DIR/doorlight.log"
LOCK=/tmp/doorlight.lock

TICK=0.125          # 循环步长
DOOR_TICKS=8        # 每 8 tick 读一次门 = 1 秒
SIM=${1:-live}
DUR=${2:-0}

STATE_URI=""
CUR=""
RAW="?"
LO=0
RO=0
DONE=0
ERR=0

log() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >> "$LOG"; }

# ---- 单实例锁（陈旧锁通过 kill -0 自动判定）----
if [ -f "$LOCK" ]; then
    op=$(cat "$LOCK" 2>/dev/null)
    # 必须同时满足：pid 存活 且 该 pid 的 cmdline 确实是本脚本，避免 pid 被复用时误判
    if [ -n "$op" ] && kill -0 "$op" 2>/dev/null && \
       grep -q 'smartlight-door/doorlight' "/proc/$op/cmdline" 2>/dev/null; then
        echo "already running (pid $op)"
        exit 3
    fi
fi
echo $$ > "$LOCK"

# ---- 日志轮转：超过 1MB 换一个 ----
if [ -f "$LOG" ]; then
    sz=$(wc -c < "$LOG" 2>/dev/null || echo 0)
    if [ "$sz" -gt 1048576 ]; then
        mv -f "$LOG" "$LOG.old" 2>/dev/null
    fi
fi

doors_open() {
    body=$(curl -s -m 1 -g "$DOORS")
    case "$body" in
        *'"isOpen"'*) ;;
        *) echo "__ERR__"; return ;;
    esac
    printf '%s' "$body" | sed 's/},{/}\n{/g' | while IFS= read -r ln; do
        n=$(printf '%s' "$ln" | grep -o '"name":"[A-Za-z]*"' | head -1 | cut -d'"' -f4)
        o=$(printf '%s' "$ln" | grep -o '"isOpen":[a-z]*' | head -1 | cut -d: -f2)
        [ "$o" = "true" ] || continue
        case "$n" in
            frontLeft|backLeft) echo L ;;
            frontRight|backRight) echo R ;;
        esac
    done | tr '\n' ' '
}

enqueue() {
    case "$1" in
        left)  p="$P_LEFT";  nm=60 ;;
        right) p="$P_RIGHT"; nm=62 ;;
        mid)   p="$P_MID";   nm=64 ;;
    esac
    hdr=$(curl -s -i -m 3 -X POST -H 'Content-Type: application/json' \
          -d "{\"name\":\"$nm\",\"purpose\":\"$p\"}" "${SM}queuedpurposes/")
    loc=$(printf '%s' "$hdr" | grep -i '^Location:' | tr -d '\r' | awk '{print $2}')
    if [ -n "$loc" ]; then
        OLD_URI="$STATE_URI"
        STATE_URI="$loc"
        CUR="$1"
        log "POST $1($nm) -> $loc"
        return 0
    fi
    log "POST $1 FAIL $(printf '%s' "$hdr" | head -1)"
    return 1
}

deluri() {
    [ -z "$1" ] && return 0
    code=$(curl -s -o /dev/null -w '%{http_code}' -m 3 -X DELETE "$HOST$1")
    log "DELETE $1 -> $code"
}

switch_to() {
    [ "$1" = "$CUR" ] && return 0
    OLD_URI=""
    enqueue "$1" || return 1
    deluri "$OLD_URI"
}

clear_light() {
    [ -z "$STATE_URI" ] && return 0
    old="$STATE_URI"
    STATE_URI=""
    CUR=""
    deluri "$old"
}

cleanup() {
    rm -f "$LOCK"
    [ "$DONE" = 1 ] && return 0
    DONE=1
    [ -n "$STATE_URI" ] && deluri "$STATE_URI"
    STATE_URI=""
    log "exit pid=$$"
    trap - INT TERM HUP EXIT
    exit 0
}
trap cleanup INT TERM HUP EXIT

END_TICKS=0
[ "$DUR" -gt 0 ] 2>/dev/null && END_TICKS=$(( DUR * 8 ))

log "start v4.0 pid=$$ mode=$SIM dur=${DUR}s 单侧=左/右红 双侧=中红"

tick=0
while :; do
    tick=$((tick + 1))
    [ "$END_TICKS" -gt 0 ] && [ "$tick" -ge "$END_TICKS" ] && break

    if [ $(( (tick - 1) % DOOR_TICKS )) -eq 0 ]; then
        if [ "$SIM" = "sim" ]; then
            s=$(cat /tmp/doorlight/sim_doors 2>/dev/null)
        else
            s=$(doors_open)
        fi
        case "$s" in
            *__ERR__*)
                [ "$ERR" = 0 ] && { log "read error, hold"; ERR=1; }
                ;;
            *)
                [ "$ERR" = 1 ] && { log "read recovered"; ERR=0; }
                if [ "$s" != "$RAW" ]; then
                    log "doors=[$s] t=$tick"
                    RAW="$s"
                fi
                nlo=0
                nro=0
                case "$s" in *L*) nlo=1 ;; esac
                case "$s" in *R*) nro=1 ;; esac
                LO=$nlo
                RO=$nro
                ;;
        esac
    fi

    if [ "$LO" = 1 ] && [ "$RO" = 1 ]; then
        want=mid
    elif [ "$LO" = 1 ]; then
        want=left
    elif [ "$RO" = 1 ]; then
        want=right
    else
        want=""
    fi

    if [ -n "$want" ]; then
        [ "$want" != "$CUR" ] && switch_to "$want"
    else
        clear_light
    fi

    # 每小时一条心跳，便于事后确认还在跑
    if [ $(( tick % 28800 )) -eq 0 ]; then
        log "alive tick=$tick cur=${CUR:-none} err=$ERR"
    fi

    sleep "$TICK"
done

log "reached duration"
DONE=1
