# -*- coding: utf-8 -*-
"""把教程里的两张 ASCII 架构图重绘成清晰的流程图片。"""
import os
from PIL import Image, ImageDraw, ImageFont

# 字体：优先微软雅黑（Windows），自动回退到 macOS / Linux 常见中文字体
CANDIDATES = [
    ("C:/Windows/Fonts/msyhbd.ttc", "C:/Windows/Fonts/msyh.ttc"),
    ("/System/Library/Fonts/PingFang.ttc", "/System/Library/Fonts/PingFang.ttc"),
    ("/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc",
     "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"),
]
for _b, _r in CANDIDATES:
    if os.path.exists(_r):
        BOLD = _b if os.path.exists(_b) else _r
        FONT = _r
        break
else:
    raise SystemExit("找不到中文字体，请安装 Noto Sans CJK 或在 CANDIDATES 里补一条路径")

# 输出到仓库的 images/（本脚本在 tools/ 下）
OUT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "images"))
os.makedirs(OUT, exist_ok=True)

S = 2  # 超采样倍数


def f(size, bold=False):
    return ImageFont.truetype(BOLD if bold else FONT, size * S)


COL_BORDER = (21, 101, 192)
COL_FILL = (238, 244, 251)
COL_TEXT = (33, 33, 33)
COL_MUTED = (97, 97, 97)
COL_ACCENT = (0, 137, 123)
COL_BG = (255, 255, 255)
COL_ARROW = (120, 144, 156)


def text_center(d, cx, cy, s, font, fill=COL_TEXT):
    bb = d.textbbox((0, 0), s, font=font)
    d.text((cx - (bb[2] - bb[0]) / 2, cy - (bb[3] - bb[1]) / 2 - bb[1]), s, font=font, fill=fill)


def box(d, x, y, w, h, title, sub=None, fill=COL_FILL, border=COL_BORDER, tcol=COL_TEXT):
    r = 10 * S
    d.rounded_rectangle([x, y, x + w, y + h], radius=r, fill=fill, outline=border, width=2 * S)
    if sub:
        tf, sf = f(15, True), f(12)
        bb1 = d.textbbox((0, 0), title, font=tf)
        bb2 = d.textbbox((0, 0), sub, font=sf)
        total = (bb1[3] - bb1[1]) + 8 * S + (bb2[3] - bb2[1])
        top = y + (h - total) / 2
        text_center(d, x + w / 2, top + (bb1[3] - bb1[1]) / 2 - bb1[1], title, tf, tcol)
        text_center(d, x + w / 2, top + (bb1[3] - bb1[1]) + 8 * S + (bb2[3] - bb2[1]) / 2 - bb2[1], sub, sf, COL_MUTED)
    else:
        text_center(d, x + w / 2, y + h / 2, title, f(15, True), tcol)


def arrow(d, x1, y1, x2, y2, label=None, lx=None):
    d.line([x1, y1, x2, y2], fill=COL_ARROW, width=2 * S)
    # 箭头
    if y2 > y1:
        d.polygon([(x2, y2), (x2 - 6 * S, y2 - 10 * S), (x2 + 6 * S, y2 - 10 * S)], fill=COL_ARROW)
    else:
        d.polygon([(x2, y2), (x2 - 6 * S, y2 + 10 * S), (x2 + 6 * S, y2 + 10 * S)], fill=COL_ARROW)
    if label:
        lf = f(11)
        bb = d.textbbox((0, 0), label, font=lf)
        w = bb[2] - bb[0]
        px = (lx if lx is not None else x1 + 14 * S)
        py = (y1 + y2) / 2 - (bb[3] - bb[1]) / 2 - bb[1]
        d.rectangle([px - 6 * S, py - 3 * S, px + w + 6 * S, py + (bb[3] - bb[1]) + 3 * S], fill=COL_BG)
        d.text((px, py), label, font=lf, fill=COL_MUTED)


# ---------------- 图 1：数据流 ----------------
W, H = 900 * S, 760 * S
img = Image.new("RGB", (W, H), COL_BG)
d = ImageDraw.Draw(img)

cx = W / 2
bw = 420 * S
bx = cx - bw / 2

rows = [
    ("车门霍尔信号", "左前 / 左后 / 右前 / 右后", COL_FILL, COL_BORDER),
    ("vehicledynamics :49525", "GET /vehicledynamics/doorsStatus/", COL_FILL, COL_BORDER),
    ("doorlight.sh（单实例，放在 /data）", "三态判定：无 / left / right / mid", (232, 245, 233), COL_ACCENT),
    ("SmartLight :49520", "POST / DELETE /smartlight/queuedpurposes/", COL_FILL, COL_BORDER),
    ("ID.Light 灯带", "60 左段红 / 62 右段红 / 64 中段红", (255, 243, 224), (230, 145, 56)),
]
bh = 92 * S
gap = 52 * S
y0 = 40 * S
labels = ["", "1 次/秒（上限）", "仅状态变化时才请求，静止 0 请求", "入队即亮，删项即灭"]

for i, (t, s, fill, border) in enumerate(rows):
    y = y0 + i * (bh + gap)
    box(d, bx, y, bw, bh, t, s, fill, border)
    if i < len(rows) - 1:
        arrow(d, cx, y + bh, cx, y + bh + gap, labels[i])

img.save(os.path.join(OUT, "flow-data.png"), "PNG")
print("flow-data.png", img.size)

# ---------------- 图 2：开机链路 ----------------
W2, H2 = 900 * S, 660 * S
img2 = Image.new("RGB", (W2, H2), COL_BG)
d2 = ImageDraw.Draw(img2)
cx2 = W2 / 2
bw2 = 480 * S
bx2 = cx2 - bw2 / 2

rows2 = [
    ("车机上电 / 开机", None, COL_FILL, COL_BORDER),
    ("/data/lge/wlan/hook.sh", "SSH 服务钩子，同步执行，必须 4ms 内返回", COL_FILL, COL_BORDER),
    ("/lge/app_rw/ssh/smartlight-agl/autostart.sh", "文件末尾的 # >>> doorlight >>> 段", COL_FILL, COL_BORDER),
    ("后台子 shell（不阻塞钩子）", "等 /data 挂载 → 等 15 秒 → setsid 拉起", (232, 245, 233), COL_ACCENT),
    ("doorlight.sh 常驻", "异常退出后 30 秒自动重拉", (232, 245, 233), COL_ACCENT),
]
bh2 = 88 * S
gap2 = 44 * S
y02 = 36 * S

for i, (t, s, fill, border) in enumerate(rows2):
    y = y02 + i * (bh2 + gap2)
    box(d2, bx2, y, bw2, bh2, t, s, fill, border)
    if i < len(rows2) - 1:
        arrow(d2, cx2, y + bh2, cx2, y + bh2 + gap2)

img2.save(os.path.join(OUT, "flow-boot.png"), "PNG")
print("flow-boot.png", img2.size)
