#!/usr/bin/env python3
"""生成 xtv 应用图标：纯黑圆角底 + 红色「X」字母标（黑红配色，原创几何绘制，非任何品牌标识复刻）。
输出 1024×1024 PNG，随后由 make_icon.sh 打包成 .icns。"""
from PIL import Image, ImageDraw, ImageFilter

S = 1024
SS = 2
W = S * SS

RED_TOP = (242, 42, 52)
RED_BOTTOM = (196, 22, 34)


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


# ---------- 背景：近黑竖渐变 + 极淡高光 ----------
bg = Image.new("RGB", (W, W), (12, 12, 13))
d = ImageDraw.Draw(bg)
top, bottom = (17, 17, 19), (5, 5, 6)
for y in range(W):
    d.line([(0, y), (W, y)], fill=lerp(top, bottom, y / W))

glow = Image.new("L", (W, W), 0)
ImageDraw.Draw(glow).ellipse([-W * 0.3, -W * 0.4, W * 0.8, W * 0.7], fill=48)
glow = glow.filter(ImageFilter.GaussianBlur(W * 0.16))
bg = Image.composite(Image.new("RGB", (W, W), (44, 20, 22)), bg, glow)

mask = Image.new("L", (W, W), 0)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, W - 1, W - 1], radius=int(W * 0.225), fill=255)
icon = Image.new("RGBA", (W, W), (0, 0, 0, 0))
icon.paste(bg, (0, 0), mask)

# ---------- 红色 X：两条粗笔画交叉，端头平切，整体略收腰 ----------
def stroke(p0, p1, w0, w1):
    """从 p0 到 p1 的四边形笔画，两端半宽 w0 / w1"""
    import math
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    L = math.hypot(dx, dy)
    ux, uy = dx / L, dy / L
    px, py = -uy, ux
    return [
        (p0[0] + px * w0, p0[1] + py * w0),
        (p1[0] + px * w1, p1[1] + py * w1),
        (p1[0] - px * w1, p1[1] - py * w1),
        (p0[0] - px * w0, p0[1] - py * w0),
    ]


cx = cy = W / 2
reach = W * 0.300          # 笔画端点到中心的距离
waist = W * 0.058          # 中心处半宽（略细，交叉处更有层次）
tip = W * 0.086            # 端点半宽（端头稍宽）

def stroke_mask(p0, p1, w):
    m = Image.new("L", (W, W), 0)
    ImageDraw.Draw(m).polygon(stroke(p0, p1, w, w), fill=255)
    return m


a0, a1 = (cx - reach, cy - reach), (cx + reach, cy + reach)   # 左上→右下
b0, b1 = (cx + reach, cy - reach), (cx - reach, cy + reach)   # 右上→左下

maskA = stroke_mask(a0, a1, tip)
maskB = stroke_mask(b0, b1, tip)

# 红色竖向渐变
grad = Image.new("RGB", (W, W), (0, 0, 0))
gdd = ImageDraw.Draw(grad)
for y in range(W):
    t = min(1.0, y / W * 1.25)
    gdd.line([(0, y), (W, y)], fill=lerp(RED_TOP, RED_BOTTOM, t))
gradA = grad
gradB = Image.eval(grad, lambda v: int(v * 0.78)).convert("RGB")   # 底下一层压暗

x = Image.new("RGBA", (W, W), (0, 0, 0, 0))
tmp = Image.new("RGB", (W, W), (0, 0, 0)); tmp.paste(gradB, (0, 0), maskB)
x.paste(tmp, (0, 0), maskB)

# A 压在 B 上面的投影，做出层次
shadow = maskA.filter(ImageFilter.GaussianBlur(W * 0.009))
shadow = Image.eval(shadow, lambda v: int(v * 0.55))
x = Image.alpha_composite(x, Image.merge("RGBA", (
    Image.new("L", (W, W), 0), Image.new("L", (W, W), 0), Image.new("L", (W, W), 0), shadow)))

tmpA = Image.new("RGB", (W, W), (0, 0, 0)); tmpA.paste(gradA, (0, 0), maskA)
x.paste(tmpA, (0, 0), maskA)

xmask = x.split()[3]

# 阴影：给 X 垫一层暗红，制造轻微厚度
sh = Image.new("RGBA", (W, W), (0, 0, 0, 0))
sh.paste(Image.new("RGB", (W, W), (110, 8, 14)), (0, 0), xmask)
sh = sh.filter(ImageFilter.GaussianBlur(W * 0.012))
sh = Image.composite(sh, Image.new("RGBA", (W, W), (0, 0, 0, 0)), mask)
icon = Image.alpha_composite(icon, sh)

icon = Image.alpha_composite(icon, x)

# 外框细高光
rim = Image.new("RGBA", (W, W), (0, 0, 0, 0))
ImageDraw.Draw(rim).rounded_rectangle([W * 0.006, W * 0.006, W - W * 0.006, W - W * 0.006],
                                     radius=int(W * 0.222), outline=(255, 255, 255, 26),
                                     width=int(W * 0.004))
icon = Image.alpha_composite(icon, rim)

icon = icon.resize((S, S), Image.LANCZOS)
icon.save("packaging/icon/icon_1024.png")
print("✅ packaging/icon/icon_1024.png")