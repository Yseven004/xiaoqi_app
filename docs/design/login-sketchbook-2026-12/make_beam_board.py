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
    img = Image.new('RGB', (W, H), BG); d = ImageDraw.Draw(img, 'RGBA'); rnd = random.Random(87)
    for gx in range(70, W, 62): d.line([(gx, 0), (gx, H)], fill=(36, 33, 29, 7), width=1)
    for gy in range(38, H, 62): d.line([(0, gy), (W, gy)], fill=(36, 33, 29, 7), width=1)
    for _ in range(380):
        x, y = rnd.randint(0, W), rnd.randint(0, H)
        d.line([(x, y), (x + rnd.randint(2, 16), y + rnd.randint(-2, 2))], fill=(120, 100, 75, 9), width=1)
    for (x, y, sx, sy) in [(48, 48, 1, 1), (W-48, 48, -1, 1), (48, H-48, 1, -1), (W-48, H-48, -1, -1)]:
        d.line([(x, y), (x + 20*sx, y)], fill=(36, 33, 29, 70), width=2)
        d.line([(x, y), (x, y + 20*sy)], fill=(36, 33, 29, 70), width=2)
    return img, d

def text(d, x, y, s, f, fill=INK, anchor='la'): d.text((x, y), s, font=f, fill=fill, anchor=anchor)

def tracked(d, x, y, s, f, fill=MUTED, tracking=2.4):
    cx = x
    for ch in s:
        d.text((cx, y), ch, font=f, fill=fill); cx += d.textlength(ch, font=f) + tracking

def swatches(d, x, y, colors):
    for i, color in enumerate(colors):
        d.ellipse([x+i*28-10, y-10, x+i*28+10, y+10], fill=color, outline=(36, 33, 29, 55), width=1)

def paste_shot(img, path, x, y, out_w, out_h, radius):
    src = Image.open(path).convert('RGB').resize((out_w, out_h), Image.LANCZOS)
    mask = Image.new('L', (out_w, out_h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, out_w-1, out_h-1], radius=radius, fill=255)
    pad = 40
    sh = Image.new('RGBA', (out_w + 2*pad, out_h + 2*pad), (0,0,0,0))
    ImageDraw.Draw(sh).rounded_rectangle([pad+4, pad+14, pad+out_w+4, pad+out_h+14], radius=radius, fill=(45,35,22,58))
    sh = sh.filter(ImageFilter.GaussianBlur(16))
    img.paste(sh, (x-pad, y-pad), sh)
    img.paste(src, (x, y), mask)

def header(d, W, title, subtitle, rule_y=270):
    text(d, 92, 56, title, font('wen', 108))
    text(d, 96, 196, subtitle, font('noto', 31), fill='#5C5347')
    for my, mtext in [(76, 'π / LOGIN WORLD'), (112, 'COLOR STUDY 02 · 2026.12')]:
        mf = font('noto', 23)
        mw = sum(d.textlength(ch, font=mf) + 3 for ch in mtext) - 3
        tracked(d, W - 92 - mw, my, mtext, mf, fill=MUTED, tracking=3)
    d.line([(92, rule_y), (W-92, rule_y)], fill=LINE, width=2)

def notes(d, W, H, fy, items):
    d.line([(92, fy), (W-92, fy)], fill=LINE, width=2)
    for (label, body), nx, nw in items:
        text(d, nx, fy + 24, label, font('wen', 30))
        f = font('noto', 22); lines, line = [], ''
        for ch in body:
            if d.textlength(line + ch, font=f) > nw: lines.append(line); line = ch
            else: line += ch
        if line: lines.append(line)
        for j, ln in enumerate(lines): text(d, nx, fy + 68 + j*32, ln, f, fill='#5C5347')
    text(d, 92, H-46, 'CRAYON BEAM STUDY — PHONE + TABLET', font('noto', 21), fill=MUTED)
    text(d, W-96, H-46, 'π / LOGIN WORLD — 2026.12', font('noto', 21), fill=MUTED, anchor='ra')

OPTIONS = [
    ('A1', '五道斜光', 'FIVE BEAMS', ['#FFE7A6', '#FFC9D6', '#C7EFE2', '#CBE2F9', '#DDCBF3'], 'beam5', [
        '五道宽虹光带，间隔更舒展；',
        '彩铅排线把光带画成手绘笔触。']),
    ('A2', '九道斜光', 'NINE BEAMS', ['#FFE7A6', '#FFC9D6', '#C7EFE2', '#CBE2F9', '#DDCBF3'], 'beam9', [
        '九道更细的虹光带，间隔更密；',
        '铺到四角，整屏覆盖更均匀。']),
    ('A3', '单色斜光', 'SINGLE-HUE BEAMS', ['#FFE7A6', '#FFC9D6', '#C7EFE2', '#CBE2F9', '#DDCBF3'], 'beamsingle', [
        '每道斜光只取一种粉彩，整体仍是彩虹；',
        '笔触和纸纹更安静，手绘感更明显。']),
]

# Board 11: portrait (phone + tablet portrait)
W, H = 3100, 1760
img, d = sheet(W, H)
header(d, W, '斜光，手绘一点', '五道 / 九道 / 单色 · 手绘彩铅斜光；带与带之间留出纸色间隔，光带铺到四角', 270)
col_w, gap, start_x, shot_y, shot_h = 917, 68, 92, 532, 844
for i, (letter, cn, en, sw, key, lines) in enumerate(OPTIONS):
    x = start_x + i * (col_w + gap)
    text(d, x, 318, letter, font('tinos', 30), fill=ACCENT)
    text(d, x + 54, 312, cn, font('wen', 52))
    tracked(d, x + 56, 382, en, font('noto', 20), tracking=2.2)
    swatches(d, x + col_w - 22 - len(sw)*28, 354, sw)
    for j, ln in enumerate(lines): text(d, x, 418 + j*34, ln, font('noto', 23), fill='#5C5347')
    paste_shot(img, SCR / f'glow-phone-{key}.png', x, shot_y, 390, 844, 30)
    paste_shot(img, SCR / f'glow-tablet-{key}.png', x + 390 + 24, shot_y, 527, 844, 34)
    text(d, x + 195, shot_y + 862, '手机 · 390 × 844', font('noto', 21), fill=MUTED, anchor='ma')
    text(d, x + 390 + 24 + 263, shot_y + 862, '平板竖屏 · 800 × 1280', font('noto', 21), fill=MUTED, anchor='ma')
notes(d, W, H, 1458, [
    (('光带', '五道、九道、单色三版都把斜光带铺到四角；带与带之间留出纸色间隔，再用彩铅排线、短笔触、纸纹和星点保留手绘感。'), 92, 940),
    (('按钮', '沿用上一轮确认：手机 264 × 46、15.5 sp，邮箱 40 dp；平板 448 × 60、19.5 sp，邮箱 52 dp。'), 1110, 980),
    (('横屏', '横屏也按竖屏的上下次序和工具相对位置重排，不分栏；见横屏板。'), 2170, 830),
])
img.save(EXPORT / '11-crayon-beam-board.png')

# Board 10 (replaced): landscape, correct portrait-order composition
W, H = 3300, 1500
img, d = sheet(W, H)
header(d, W, '横屏，按竖屏的比例', '平板横屏 · 保留竖屏的上下次序和工具相对位置；只按横屏调比例；操作区居中置底，不分栏', 270)
land_w, land_h = 1000, 625
start_x = (W - (3*land_w + 2*70)) // 2
label_y, shot_y = 330, 478
for i, (letter, cn, en, sw, key, lines) in enumerate(OPTIONS):
    x = start_x + i * (land_w + 70)
    text(d, x, label_y, letter, font('tinos', 30), fill=ACCENT)
    text(d, x + 54, label_y - 6, cn, font('wen', 46))
    tracked(d, x + 56, label_y + 52, en, font('noto', 19), tracking=2.1)
    swatches(d, x + land_w - 8 - len(sw)*28, label_y + 32, sw)
    text(d, x, label_y + 86, lines[0] + lines[1], font('noto', 21), fill='#5C5347')
    paste_shot(img, SCR / f'glow-landscape-{key}.png', x, shot_y, land_w, land_h, 26)
    text(d, x + land_w/2, shot_y + land_h + 20, '平板横屏 · 1280 × 800', font('noto', 21), fill=MUTED, anchor='ma')
notes(d, W, H, 1190, [
    (('构图', '保持竖屏的上下次序和工具相对位置：标题在上、坐标纸和 π 在中间、铅笔橡皮在下方、书堆和烧瓶仍在底部角落；只按横屏拉宽和调间距。操作区仍居中置底，不分栏。'), 92, 1000),
    (('光带', '五道更舒展，九道覆盖更均匀，单色更安静；三版都用手绘排线、不均匀笔触和纸色间隔画出斜光。'), 1150, 1000),
    (('状态', '仅设计提案，未改应用代码；按钮沿用上一轮收小尺寸。'), 2200, 950),
])
img.save(EXPORT / '10-glow-landscape-board.png')
print('saved beam boards')
