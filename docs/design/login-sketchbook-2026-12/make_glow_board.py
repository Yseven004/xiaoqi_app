from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import random

ROOT = Path(r'C:\Users\20833\Desktop\xiaoqi_app')
DESIGN = ROOT / 'docs/design/login-sketchbook-2026-12'
SCR = DESIGN / 'screens'
EXPORT = DESIGN / 'export'
FONTS = ROOT / 'assets/fonts'
BG = '#F4EFE4'; INK = '#24211D'; MUTED = '#7A7264'; ACCENT = '#E9897C'; LINE = (36, 33, 29, 30)

def font(name, size):
    if name == 'wen': return ImageFont.truetype(str(FONTS / 'LXGWWenKai-Regular.ttf'), size)
    if name == 'tinos': return ImageFont.truetype(str(FONTS / 'Tinos-Italic.ttf'), size)
    return ImageFont.truetype(str(FONTS / 'NotoSansCJKsc-Regular.otf'), size)

def sheet(W, H):
    img = Image.new('RGB', (W, H), BG)
    d = ImageDraw.Draw(img, 'RGBA')
    rnd = random.Random(87)
    for gx in range(70, W, 62): d.line([(gx, 0), (gx, H)], fill=(36, 33, 29, 7), width=1)
    for gy in range(38, H, 62): d.line([(0, gy), (W, gy)], fill=(36, 33, 29, 7), width=1)
    for _ in range(380):
        x, y = rnd.randint(0, W), rnd.randint(0, H)
        d.line([(x, y), (x + rnd.randint(2, 16), y + rnd.randint(-2, 2))], fill=(120, 100, 75, 9), width=1)
    for (x, y, sx, sy) in [(48, 48, 1, 1), (W-48, 48, -1, 1), (48, H-48, 1, -1), (W-48, H-48, -1, -1)]:
        d.line([(x, y), (x + 20*sx, y)], fill=(36, 33, 29, 70), width=2)
        d.line([(x, y), (x, y + 20*sy)], fill=(36, 33, 29, 70), width=2)
    return img, d

def text(d, x, y, s, f, fill=INK, anchor='la'):
    d.text((x, y), s, font=f, fill=fill, anchor=anchor)

def tracked(d, x, y, s, f, fill=MUTED, tracking=2.4):
    cx = x
    for ch in s:
        d.text((cx, y), ch, font=f, fill=fill)
        cx += d.textlength(ch, font=f) + tracking

def swatches(d, x, y, colors):
    for i, color in enumerate(colors):
        d.ellipse([x+i*28-10, y-10, x+i*28+10, y+10], fill=color, outline=(36, 33, 29, 55), width=1)

def paste_shot(img, path, x, y, out_w, out_h, radius, shadow=True):
    src = Image.open(path).convert('RGB').resize((out_w, out_h), Image.LANCZOS)
    mask = Image.new('L', (out_w, out_h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, out_w-1, out_h-1], radius=radius, fill=255)
    if shadow:
        pad = 40
        sh = Image.new('RGBA', (out_w + 2*pad, out_h + 2*pad), (0,0,0,0))
        ImageDraw.Draw(sh).rounded_rectangle([pad+4, pad+14, pad+out_w+4, pad+out_h+14], radius=radius, fill=(45,35,22,58))
        sh = sh.filter(ImageFilter.GaussianBlur(16))
        img.paste(sh, (x-pad, y-pad), sh)
    img.paste(src, (x, y), mask)

def header(img, d, W, title, subtitle, meta1, meta2, rule_y=270):
    text(d, 92, 56, title, font('wen', 108))
    text(d, 96, 196, subtitle, font('noto', 31), fill='#5C5347')
    for my, mtext in [(76, meta1), (112, meta2)]:
        mf = font('noto', 23)
        mw = sum(d.textlength(ch, font=mf) + 3 for ch in mtext) - 3
        tracked(d, W - 92 - mw, my, mtext, mf, fill=MUTED, tracking=3)
    d.line([(92, rule_y), (W-92, rule_y)], fill=LINE, width=2)

def notes(d, W, H, fy, items):
    d.line([(92, fy), (W-92, fy)], fill=LINE, width=2)
    for (label, body), nx, nw in items:
        text(d, nx, fy + 24, label, font('wen', 30))
        f = font('noto', 22)
        lines, line = [], ''
        for ch in body:
            if d.textlength(line + ch, font=f) > nw:
                lines.append(line); line = ch
            else:
                line += ch
        if line: lines.append(line)
        for j, ln in enumerate(lines):
            text(d, nx, fy + 68 + j*32, ln, f, fill='#5C5347')
    text(d, 92, H-46, 'COLOR STUDY 02 — PHONE + TABLET', font('noto', 21), fill=MUTED)
    text(d, W-96, H-46, 'π / LOGIN WORLD — 2026.12', font('noto', 21), fill=MUTED, anchor='ra')

THEMES = [
    ('A', '斜光', 'PRISM BEAM', ['#FFE8A8', '#FFD8C1', '#FFCCD9', '#CBE2F9', '#C7EFE2'], 'beam', [
        '一束斜向柔光穿过画面，四角留出奶油纸；',
        '克制、有方向，也最安静。']),
    ('B', '日晕', 'HALO BLOOM', ['#FFE7AE', '#FFD9DE', '#C6EEE1', '#C9E1FA', '#DCCBF2'], 'halo', [
        '彩虹光收拢成一圈日晕，围绕着坐标纸；',
        '中心最亮，视线更聚焦。']),
    ('C', '旋光', 'SPINNING RIBBONS', ['#FFE6A5', '#FFCEDB', '#C7EEE1', '#C9E1FA', '#DDCBF3'], 'ribbon', [
        '几道彩铅光带绕着插画旋转；',
        '手绘感最强，也最大胆。']),
]

# ---------- Board 09: phone + tablet portrait ----------
W, H = 3100, 1760
img, d = sheet(W, H)
header(img, d, W, '光，换个走法', '彩虹光晕 · 三种走光方向 / 手机 + 平板竖屏', 'π / LOGIN WORLD', 'COLOR STUDY 02 · 2026.12')
col_w, gap, start_x = 917, 68, 92
shot_y, shot_h = 532, 844
for i, (letter, cn, en, sw, key, lines) in enumerate(THEMES):
    x = start_x + i * (col_w + gap)
    text(d, x, 318, letter, font('tinos', 30), fill=ACCENT)
    text(d, x + 34, 312, cn, font('wen', 52))
    tracked(d, x + 36, 382, en, font('noto', 20), tracking=2.2)
    swatches(d, x + col_w - 22 - (len(sw) * 28), 354, sw)
    for j, ln in enumerate(lines):
        text(d, x, 418 + j*34, ln, font('noto', 23), fill='#5C5347')
    paste_shot(img, SCR / f'glow-phone-{key}.png', x, shot_y, 390, 844, 30)
    paste_shot(img, SCR / f'glow-tablet-{key}.png', x + 390 + 24, shot_y, 527, 844, 34)
    text(d, x + 195, shot_y + 862, '手机 · 390 × 844', font('noto', 21), fill=MUTED, anchor='ma')
    text(d, x + 390 + 24 + 263, shot_y + 862, '平板竖屏 · 800 × 1280', font('noto', 21), fill=MUTED, anchor='ma')
notes(d, W, H, 1458, [
    (('方向', 'A 斜光 / B 日晕 / C 旋光。三版都保留彩虹光晕的多彩和手绘纸纹，只改变光的走向与聚散。'), 92, 940),
    (('按钮', '沿用上一轮确认的尺寸：手机 264 × 46、15.5 sp，邮箱 40 dp；平板 448 × 60、19.5 sp，邮箱 52 dp。'), 1110, 980),
    (('横屏', '横屏也已重新排成整屏构图，不分栏；操作区仍居中置底，见横屏板。'), 2170, 830),
])
img.save(EXPORT / '09-glow-directions-board.png')

print('saved board 09')
