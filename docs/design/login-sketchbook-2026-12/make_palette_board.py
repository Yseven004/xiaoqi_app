from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import random

ROOT = Path(r'C:\Users\20833\Desktop\xiaoqi_app')
DESIGN = ROOT / 'docs/design/login-sketchbook-2026-12'
SCR = DESIGN / 'screens'
EXPORT = DESIGN / 'export'
FONTS = ROOT / 'assets/fonts'
OUT = EXPORT / '08-color-palette-board.png'

W, H = 3100, 1760
BG = '#F4EFE4'
INK = '#24211D'
MUTED = '#7A7264'
ACCENT = '#E9897C'
LINE = (36, 33, 29, 30)

def font(name, size, italic=False):
    if name == 'wen':
        return ImageFont.truetype(str(FONTS / 'LXGWWenKai-Regular.ttf'), size)
    if name == 'serif':
        return ImageFont.truetype(str(FONTS / 'NotoSerifCJKsc-Regular.otf'), size)
    if name == 'tinos':
        return ImageFont.truetype(str(FONTS / 'Tinos-Italic.ttf'), size)
    return ImageFont.truetype(str(FONTS / 'NotoSansCJKsc-Regular.otf'), size)

# Warm paper with very subtle hand-grid.
img = Image.new('RGB', (W, H), BG)
d = ImageDraw.Draw(img, 'RGBA')
rnd = random.Random(87)
for gx in range(70, W, 62):
    d.line([(gx, 0), (gx, H)], fill=(36, 33, 29, 7), width=1)
for gy in range(38, H, 62):
    d.line([(0, gy), (W, gy)], fill=(36, 33, 29, 7), width=1)
# paper fibers
for _ in range(380):
    x, y = rnd.randint(0, W), rnd.randint(0, H)
    d.line([(x, y), (x + rnd.randint(2, 16), y + rnd.randint(-2, 2))], fill=(120, 100, 75, 9), width=1)
# corner ticks
for (x, y, sx, sy) in [(48, 48, 1, 1), (W-48, 48, -1, 1), (48, H-48, 1, -1), (W-48, H-48, -1, -1)]:
    d.line([(x, y), (x + 20*sx, y)], fill=(36, 33, 29, 70), width=2)
    d.line([(x, y), (x, y + 20*sy)], fill=(36, 33, 29, 70), width=2)

def text(x, y, s, f, fill=INK, anchor='la', spacing=0):
    d.text((x, y), s, font=f, fill=fill, anchor=anchor, spacing=spacing)

def tracked(x, y, s, f, fill=MUTED, tracking=2.4):
    # tiny letterspaced caps
    cx = x
    for ch in s:
        d.text((cx, y), ch, font=f, fill=fill)
        cx += d.textlength(ch, font=f) + tracking

# Header.
text(92, 56, '换一张底纸', font('wen', 108))
text(96, 196, 'π 登录页 · 三种手绘底色，同步把主按钮和邮箱入口收小', font('noto', 31), fill='#5C5347')
for my, mtext in [(76, 'π / LOGIN WORLD'), (112, 'COLOR STUDY · 2026.12')]:
    mf = font('noto', 23)
    mwidth = sum(d.textlength(ch, font=mf) + 3 for ch in mtext) - 3
    tracked(W - 92 - mwidth, my, mtext, mf, fill=MUTED, tracking=3)
d.line([(92, 270), (W-92, 270)], fill=LINE, width=2)

themes = [
    ('A', '奶油日光', 'SUNLIT BUTTER', ['#FFF1CE', '#FFE08A', '#E7B247', '#F3A7B5'],
     '黄油纸底，手绘日光射线与细排线。暖、亮，像晒过的手账。', 'butter'),
    ('B', '蜜桃手账', 'PEACH BLUSH', ['#FFEAE6', '#FFC9D4', '#E99DAD', '#FFD5C3'],
     '蜜桃粉晕开的纸面，彩铅弧线和细排线。更柔和、亲密。', 'peach'),
    ('C', '彩虹光晕', 'CRAYON GLOW', ['#FFE5A0', '#FFC5D2', '#BFEBDD', '#C6DDF8', '#D8C8F1'],
     '奶油纸上叠着奶油黄、蜜桃粉、薄荷与雾蓝光晕，像彩铅涂开的彩虹。', 'glow'),
]

def device_shot(path, out_w, out_h, radius):
    src = Image.open(path).convert('RGB')
    # Deterministic high-quality downscale.
    src = src.resize((out_w, out_h), Image.LANCZOS)
    mask = Image.new('L', (out_w, out_h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, out_w-1, out_h-1], radius=radius, fill=255)
    # Soft, slightly offset paper shadow.
    pad = 46
    shadow = Image.new('RGBA', (out_w + 2*pad, out_h + 2*pad), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle([pad + 6, pad + 18, pad + out_w + 6, pad + out_h + 18], radius=radius, fill=(45, 35, 22, 64))
    shadow = shadow.filter(ImageFilter.GaussianBlur(18))
    return src, mask, shadow

start_x = 92
col_w = 917
gap = 68
shot_y = 532
shot_h = 844
for i, (letter, cn, en, swatches, desc, key) in enumerate(themes):
    x = start_x + i * (col_w + gap)
    # Column label block.
    text(x, 318, letter, font('tinos', 30), fill=ACCENT)
    text(x + 34, 312, cn, font('wen', 52))
    tracked(x + 36, 382, en, font('noto', 20), fill=MUTED, tracking=2.2)
    # Swatches at right of the title line.
    sw_x = x + col_w - 22 - (len(swatches) * 28)
    for sx, color in zip(range(sw_x, col_w + x, 28), swatches):
        d.ellipse([sx-10, 344, sx+10, 364], fill=color, outline=(36, 33, 29, 55), width=1)
    # Description; two lines if needed.
    lines = [desc[:19], desc[19:]] if len(desc) > 22 else [desc]
    # Simpler explicit wrap for the known copy.
    wraps = {
        'butter': ['黄油纸底，手绘日光射线与细排线。', '暖、亮，像晒过的手账。'],
        'peach': ['蜜桃粉晕开的纸面，彩铅弧线和细排线。', '更柔和、亲密。'],
        'glow': ['奶油纸上叠着奶油黄、蜜桃粉、薄荷与雾蓝光晕，', '像彩铅涂开的彩虹。'],
    }[key]
    for j, line in enumerate(wraps):
        text(x, 418 + j*34, line, font('noto', 23), fill='#5C5347')

    phone = SCR / f'palette-phone-{key}.png'
    tablet = SCR / f'palette-tablet-{key}.png'
    pimg, pmask, pshadow = device_shot(phone, 390, 844, 30)
    timg, tmask, tshadow = device_shot(tablet, 527, 844, 34)
    img.paste(pshadow, (x - 46, shot_y - 46), pshadow)
    img.paste(timg, (x + 390 + 24, shot_y), tmask)
    # Shadow for tablet is not used; add a subtle one behind the phone only.
    img.paste(pimg, (x, shot_y), pmask)
    text(x + 195, shot_y + 862, '手机 · 390 × 844', font('noto', 21), fill=MUTED, anchor='ma')
    text(x + 390 + 24 + 263, shot_y + 862, '平板 · 800 × 1280', font('noto', 21), fill=MUTED, anchor='ma')

# Footer note block.
fy = 1458
d.line([(92, fy), (W-92, fy)], fill=LINE, width=2)
notes = [
    ('按钮', '手机 264 × 46 · 15.5 sp，邮箱图标 40 dp · 标签 11.5 sp；平板 448 × 60 · 19.5 sp，邮箱图标 52 dp · 标签 13.5 sp。正式实现保留 48 dp 触控区。'),
    ('手绘', '透明手绘插画叠在程序生成的手绘纸底上：水彩色粉晕染、彩铅射线与弧线、斜线排线、散落星点、纸纹；控件仍用系统字体。'),
    ('状态', '仅设计提案，未改应用代码。确认底色与按钮尺寸后再接入；同一套底色同时用于手机和平板。'),
]
note_x = [92, 1110, 2170]
note_w = [940, 980, 830]
for (label, body), nx, nw in zip(notes, note_x, note_w):
    text(nx, fy + 24, label, font('wen', 30))
    # wrap roughly at text width using current font.
    f = font('noto', 22)
    words = body
    lines, line = [], ''
    for ch in words:
        if d.textlength(line + ch, font=f) > nw:
            lines.append(line)
            line = ch
        else:
            line += ch
    if line:
        lines.append(line)
    for j, line in enumerate(lines):
        text(nx, fy + 68 + j*32, line, f, fill='#5C5347')

text(W-96, H-46, 'π / LOGIN WORLD — 2026.12', font('noto', 21), fill=MUTED, anchor='ra')
text(92, H-46, 'COLOR STUDY — PHONE + TABLET', font('noto', 21), fill=MUTED)

img.save(OUT)
print('saved', OUT, img.size)
