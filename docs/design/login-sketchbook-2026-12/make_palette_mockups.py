# Generates the hand-drawn palette studies (phone + tablet). Design-only.
from pathlib import Path
import math, random, re

ROOT = Path(r'C:\Users\20833\Desktop\xiaoqi_app')
DESIGN = ROOT / 'docs/design/login-sketchbook-2026-12'
MOCK = (DESIGN / 'mockups.html').read_text(encoding='utf-8')
STATUS = re.search(r'<div class="statusbar">.*?</div>', MOCK, re.S).group(0)

THEMES = {
    'butter': {
        'name': '奶油日光',
        'en': 'SUNLIT BUTTER',
        'base': 'radial-gradient(112% 82% at 50% 42%, #FFFDF5 0%, #FFF6DF 23%, #FFE9B8 56%, #FFDD95 100%)',
        'ink': '#6E4B17',
    },
    'peach': {
        'name': '蜜桃手账',
        'en': 'PEACH BLUSH',
        'base': 'radial-gradient(112% 82% at 50% 42%, #FFFBF8 0%, #FFF0EC 24%, #FFD7DD 58%, #FFC1CF 100%)',
        'ink': '#7C3E49',
    },
    'glow': {
        'name': '彩虹光晕',
        'en': 'CRAYON GLOW',
        'base': 'radial-gradient(50% 38% at 12% 18%, rgba(255,231,166,.95) 0%, transparent 70%), radial-gradient(48% 36% at 90% 20%, rgba(255,203,216,.92) 0%, transparent 70%), radial-gradient(50% 38% at 90% 76%, rgba(190,238,222,.9) 0%, transparent 70%), radial-gradient(52% 40% at 8% 72%, rgba(198,221,248,.95) 0%, transparent 70%), radial-gradient(60% 38% at 50% 102%, rgba(255,216,196,.9) 0%, transparent 75%), #FFFAEF',
        'ink': '#3D4150',
    },
}

def sparkle(cx, cy, r, color, rot=0, opacity=.82):
    d = (f'M0 {-r:.2f} C{0.14*r:.2f} {-0.18*r:.2f} {0.18*r:.2f} {-0.14*r:.2f} {r:.2f} 0 '
         f'C{0.18*r:.2f} {0.14*r:.2f} {0.14*r:.2f} {0.18*r:.2f} 0 {r:.2f} '
         f'C{-0.14*r:.2f} {0.18*r:.2f} {-0.18*r:.2f} {0.14*r:.2f} {-r:.2f} 0 '
         f'C{-0.18*r:.2f} {-0.14*r:.2f} {-0.14*r:.2f} {-0.18*r:.2f} 0 {-r:.2f} Z')
    return (f'<g transform="translate({cx:.2f} {cy:.2f}) rotate({rot})" opacity="{opacity}">'
            f'<path d="{d}" fill="{color}"/></g>')

def dot(cx, cy, r, color, opacity=.7):
    return f'<circle cx="{cx:.2f}" cy="{cy:.2f}" r="{r:.2f}" fill="{color}" opacity="{opacity}"/>'

def angles(n, seed, jitter=.18):
    rnd = random.Random(seed)
    return [2*math.pi*i/n + rnd.uniform(-jitter, jitter) for i in range(n)]

def rays(cx, cy, rx0, ry0, rx1, ry1, n, color, width, opacity, seed, length_jitter=.18, width_jitter=.25):
    rnd = random.Random(seed)
    parts = [f'<g fill="none" stroke="{color}" stroke-width="{width}" stroke-linecap="round" opacity="{opacity}">']
    for a in angles(n, seed+3):
        l = rnd.uniform(1-length_jitter, 1)
        parts.append(f'<path d="M{cx+math.cos(a)*rx0:.1f} {cy+math.sin(a)*ry0:.1f} L{cx+math.cos(a)*(rx0+(rx1-rx0)*l):.1f} {cy+math.sin(a)*(ry0+(ry1-ry0)*l):.1f}" stroke-width="{width*rnd.uniform(1-width_jitter,1+width_jitter):.2f}"/>')
    parts.append('</g>')
    return ''.join(parts)

def arc(cx, cy, rx, ry, a0, a1, color, width, opacity, seed, jitter=.035):
    rnd = random.Random(seed)
    n = 26
    pts = []
    for i in range(n+1):
        a = a0 + (a1-a0)*i/n
        jr = 1 + rnd.uniform(-jitter, jitter)
        pts.append((cx+math.cos(a)*rx*jr, cy+math.sin(a)*ry*jr))
    d = 'M' + ' L'.join(f'{x:.1f} {y:.1f}' for x,y in pts)
    return (f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{width}" '
            f'stroke-linecap="round" opacity="{opacity}"/>')

def hatch(cx, cy, bw, bh, count, angle, color, width, opacity, seed):
    rnd = random.Random(seed)
    parts = [f'<g fill="none" stroke="{color}" stroke-width="{width}" stroke-linecap="round" opacity="{opacity}">']
    a = math.radians(angle)
    for i in range(count):
        x = cx + rnd.uniform(-bw/2, bw/2)
        y = cy + rnd.uniform(-bh/2, bh/2)
        l = rnd.uniform(.55, 1.0) * min(bw, bh) * .65
        dx, dy = math.cos(a)*l/2, math.sin(a)*l/2
        parts.append(f'<path d="M{x-dx:.1f} {y-dy:.1f} Q{x+rnd.uniform(-2,2):.1f} {y+rnd.uniform(-2,2):.1f} {x+dx:.1f} {y+dy:.1f}"/>')
    parts.append('</g>')
    return ''.join(parts)

def blobs(specs, tag, w, h, device):
    out = []
    for cx, cy, rx, ry, color, op in specs:
        out.append(f'<ellipse cx="{cx*w:.1f}" cy="{cy*h:.1f}" rx="{rx*w:.1f}" ry="{ry*h:.1f}" fill="{color}" opacity="{op}" filter="url(#wash-{tag}-{device})"/>')
    return ''.join(out)

def bg_svg(theme, w, h, device):
    cx, cy = w*.5, h*.43
    tag = theme
    defs = f'''<defs>
      <filter id="wash-{tag}-{device}" x="-35%" y="-35%" width="170%" height="170%">
        <feTurbulence type="fractalNoise" baseFrequency="{0.011*390/w:.5f}" numOctaves="3" seed="7" result="n"/>
        <feDisplacementMap in="SourceGraphic" in2="n" scale="{w*0.085:.1f}" xChannelSelector="R" yChannelSelector="G"/>
        <feGaussianBlur stdDeviation="{w*0.018:.1f}"/>
      </filter>
      <filter id="rough-{tag}-{device}" x="-25%" y="-25%" width="150%" height="150%">
        <feTurbulence type="fractalNoise" baseFrequency="{0.035*390/w:.5f}" numOctaves="2" seed="5" result="n"/>
        <feDisplacementMap in="SourceGraphic" in2="n" scale="{w*0.008:.1f}" xChannelSelector="R" yChannelSelector="G"/>
      </filter>
    </defs>'''
    body = ''
    if tag == 'butter':
        body += blobs([
            (.50, .43, .47, .35, '#FFE08A', .72),
            (.14, .80, .23, .17, '#FFE7AE', .7),
            (.88, .18, .20, .16, '#FFF0C4', .8),
            (.84, .72, .18, .13, '#FFD98C', .7),
            (.50, .43, .30, .24, '#FFF9E9', .55),
        ], tag, w, h, device)
        body += f'<g filter="url(#rough-{tag}-{device})">'
        body += rays(cx, cy, w*.36, h*.29, w*.52, h*.42, 26, '#E7B247', w*.005, .32, 21)
        body += arc(cx, cy, w*.39, h*.315, math.radians(196), math.radians(338), '#E5AD3E', w*.006, .42, 6)
        body += arc(cx, cy, w*.42, h*.34, math.radians(14), math.radians(154), '#E5AD3E', w*.0045, .36, 8)
        body += hatch(w*.13, h*.16, w*.22, h*.16, 9, -26, '#E4AF3E', w*.0035, .38, 5)
        body += hatch(w*.88, h*.82, w*.2, h*.14, 8, -32, '#E4AF3E', w*.0035, .34, 7)
        body += hatch(w*.10, h*.69, w*.17, h*.12, 7, -22, '#E9B84C', w*.0035, .30, 9)
        body += '</g>'
        for (x, y, r, c) in [(.16,.28,.017,'#F2C35A'),(.84,.34,.015,'#F2C35A'),(.26,.88,.014,'#F3A7B5'),(.74,.90,.016,'#F2C35A'),(.06,.50,.012,'#F3A7B5')]:
            body += sparkle(x*w, y*h, r*w*1.7, c, rot=10)
        for (x, y, r) in [(.07,.32,.006),(.33,.10,.004),(.93,.55,.006),(.57,.93,.005),(.18,.58,.004),(.70,.79,.004)]:
            body += dot(x*w, y*h, r*w*1.4, '#FFF8E6', .75)
    elif tag == 'peach':
        body += blobs([
            (.50, .43, .48, .36, '#FFC9D4', .58),
            (.16, .20, .26, .19, '#FFE2E7', .72),
            (.86, .20, .20, .16, '#FFD8DF', .64),
            (.82, .80, .23, .16, '#FFD5C3', .58),
            (.18, .80, .22, .16, '#FFE3E6', .7),
            (.50, .43, .30, .24, '#FFF9F5', .58),
        ], tag, w, h, device)
        body += f'<g filter="url(#rough-{tag}-{device})">'
        body += arc(cx, cy, w*.40, h*.32, math.radians(192), math.radians(350), '#EA9DAD', w*.006, .42, 12)
        body += arc(cx, cy, w*.43, h*.345, math.radians(18), math.radians(150), '#E88F9F', w*.0045, .36, 14)
        body += arc(cx, cy, w*.35, h*.28, math.radians(40), math.radians(110), '#F6B8C2', w*.004, .42, 16)
        body += hatch(w*.13, h*.17, w*.22, h*.15, 8, -28, '#EC9DAB', w*.0035, .36, 15)
        body += hatch(w*.87, h*.84, w*.2, h*.14, 8, -30, '#EC9DAB', w*.0035, .32, 17)
        body += hatch(w*.86, h*.40, w*.14, h*.12, 6, -18, '#E88F9F', w*.0035, .28, 19)
        body += '</g>'
        for (x, y, r, c) in [(.14,.58,.016,'#F0B2BE'),(.82,.62,.014,'#F3C170'),(.24,.88,.014,'#F3C170'),(.78,.10,.012,'#F0B2BE'),(.92,.30,.012,'#F3C170')]:
            body += sparkle(x*w, y*h, r*w*1.7, c, rot=8)
        for (x, y, r) in [(.08,.34,.005),(.32,.09,.004),(.92,.46,.006),(.58,.93,.005),(.18,.64,.004),(.65,.78,.004)]:
            body += dot(x*w, y*h, r*w*1.4, '#FFF7F2', .8)
    else:
        body += blobs([
            (.25, .23, .27, .20, '#FFE5A0', .78),
            (.78, .22, .24, .19, '#FFC5D2', .78),
            (.86, .56, .22, .20, '#BFEBDD', .72),
            (.14, .56, .24, .22, '#C6DDF8', .75),
            (.26, .83, .25, .17, '#D8C8F1', .72),
            (.78, .83, .24, .17, '#FFD5C1', .72),
            (.50, .43, .33, .27, '#FFFBF0', .68),
            (.50, .43, .45, .34, '#FFF7E8', .32),
        ], tag, w, h, device)
        body += f'<g filter="url(#rough-{tag}-{device})">'
        body += rays(cx, cy, w*.36, h*.29, w*.51, h*.41, 30, '#E4B24C', w*.0042, .26, 31)
        body += arc(cx, cy, w*.40, h*.32, math.radians(188), math.radians(338), '#DE9BAC', w*.005, .40, 34)
        body += arc(cx, cy, w*.43, h*.345, math.radians(20), math.radians(160), '#7BB9AA', w*.0045, .36, 36)
        body += arc(cx, cy, w*.36, h*.29, math.radians(52), math.radians(120), '#7D9FC4', w*.004, .36, 38)
        body += arc(cx, cy, w*.47, h*.38, math.radians(210), math.radians(250), '#B29AD7', w*.004, .30, 40)
        body += hatch(w*.13, h*.16, w*.21, h*.15, 7, -28, '#E5A35D', w*.0035, .30, 41)
        body += hatch(w*.87, h*.84, w*.2, h*.14, 7, -32, '#9FCFC0', w*.0035, .30, 43)
        body += hatch(w*.88, h*.40, w*.14, h*.12, 6, -18, '#9AB2D6', w*.0035, .28, 45)
        body += '</g>'
        for (x, y, r, c) in [(.12,.38,.016,'#F2C35A'),(.84,.34,.014,'#F2C35A'),(.24,.88,.014,'#F3A7B5'),(.74,.91,.014,'#F3C569'),(.93,.68,.013,'#FFF9E9'),(.06,.76,.012,'#FFF9E9')]:
            body += sparkle(x*w, y*h, r*w*1.7, c, rot=8)
        for (x, y, r, c) in [(.07,.30,.006,'#FFF8E6'),(.32,.10,.004,'#FFF8E6'),(.92,.50,.006,'#FFF8E6'),(.58,.93,.005,'#FFF8E6'),(.18,.62,.004,'#F3A7B5'),(.68,.78,.004,'#9FCFC0')]:
            body += dot(x*w, y*h, r*w*1.4, c, .8)
    return f'<svg class="bg-layer" viewBox="0 0 {w} {h}" width="{w}" height="{h}" aria-hidden="true" xmlns="http://www.w3.org/2000/svg">{defs}{body}</svg>'

DEVICE = {
 'phone': {
   'w': 390, 'h': 844, 'art': 'screens/@phone-art-transparent.png',
   'phone': True,
   'css': '''--cta-top:580px;--cta-w:264px;--cta-h:46px;--cta-font:15.5px;--cta-spacing:.8px;
             --email-top:642px;--email-icon:40px;--email-gap:6px;--email-label:11.5px;
             --terms-top:757px;--terms-gap:7px;--terms-font:11.5px;--check:15px;''',
   'file':'palette-phone.html',
 },
 'tablet': {
   'w': 800, 'h': 1280, 'art': 'screens/@tablet-art-transparent.png',
   'phone': False,
   'css': '''--cta-top:900px;--cta-w:448px;--cta-h:60px;--cta-font:19.5px;--cta-spacing:1px;
             --email-top:980px;--email-icon:52px;--email-gap:8px;--email-label:13.5px;
             --terms-top:1120.8px;--terms-gap:8px;--terms-font:13.5px;--check:18px;''',
   'file':'palette-tablet.html',
 },
}

def html_for(device):
    d = DEVICE[device]
    w, h = d['w'], d['h']
    screens = []
    for theme, t in THEMES.items():
        screens.append(f'''<div class="screen theme-{theme} active" data-theme="{theme}" style="width:{w}px;height:{h}px;background:{t['base']};{d['css']}">
  {bg_svg(theme, w, h, device)}
  <img class="art" src="{d['art']}" alt="">
  {STATUS}
  <button class="primary" type="button"><span>输入邀请码</span></button>
  <button class="email-entry" type="button" aria-label="用邮箱登录"><img src="../../../assets/login/pi_login_mail.svg" alt=""><span class="label">用邮箱登录</span></button>
  <div class="terms"><span class="checkbox" aria-hidden="true"></span><p>我已阅读并同意<a href="#">《用户协议》</a>和<a href="#">《隐私政策》</a></p></div>
  <div class="home-indicator"></div>
</div>''')
    status_css = '''
      .statusbar{position:absolute;top:0;left:0;right:0;height:44px;display:flex;align-items:center;justify-content:space-between;padding:0 28px;z-index:8;font-weight:600;font-size:14.5px;color:#24211d;letter-spacing:.1px}
      .status-icons{display:flex;align-items:center;gap:7px;height:18px}
      .status-icons svg{display:block;height:16px;width:auto;color:#24211d}
    '''
    return f'''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width={w}, initial-scale=1">
<title>π 登录 · 底色探索</title>
<style>
@font-face{{font-family:'NotoCJK';src:url('../../../assets/fonts/NotoSansCJKsc-Regular.otf') format('opentype');font-display:block}}
*{{box-sizing:border-box}}
html,body{{margin:0;padding:0;background:#e9e3d7}}
body{{font-family:'NotoCJK',sans-serif;color:#24211d;-webkit-font-smoothing:antialiased;text-rendering:geometricPrecision}}
.screen{{position:relative;overflow:hidden;isolation:isolate;display:none}}
.screen.active{{display:block}}
.bg-layer{{position:absolute;inset:0;z-index:1;display:block}}
.art{{position:absolute;inset:0;width:100%;height:100%;z-index:2;display:block;object-fit:fill}}
.grain{{display:none}}
.screen::after{{content:"";position:absolute;inset:0;z-index:3;pointer-events:none;opacity:.26;mix-blend-mode:multiply;
  background-image:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='220' height='220'><filter id='n'><feTurbulence type='fractalNoise' baseFrequency='.82' numOctaves='2' stitchTiles='stitch'/><feColorMatrix type='saturate' values='0'/></filter><rect width='220' height='220' filter='url(%23n)' opacity='.22'/></svg>");
  background-size:260px 260px}}
{status_css}
.primary{{position:absolute;left:50%;top:var(--cta-top);width:var(--cta-w);height:var(--cta-h);transform:translateX(-50%);z-index:5;border:0;border-radius:999px;background:#171614;color:#fffdf8;font-family:'NotoCJK',sans-serif;font-weight:600;font-size:var(--cta-font);letter-spacing:var(--cta-spacing);display:flex;align-items:center;justify-content:center;box-shadow:0 12px 26px rgba(44,34,22,.18),0 1px 0 rgba(255,255,255,.06) inset}}
.email-entry{{position:absolute;left:50%;top:var(--email-top);transform:translateX(-50%);z-index:5;border:0;background:none;padding:0;display:flex;flex-direction:column;align-items:center;gap:var(--email-gap)}}
.email-entry img{{display:block;width:var(--email-icon);height:var(--email-icon)}}
.email-entry .label{{font-family:'NotoCJK',sans-serif;font-size:var(--email-label);line-height:1.2;color:rgba(36,33,29,.78);letter-spacing:.35px}}
.terms{{position:absolute;left:24px;right:24px;top:var(--terms-top);z-index:5;display:flex;align-items:center;justify-content:center;gap:var(--terms-gap)}}
.terms .checkbox{{width:var(--check);height:var(--check);border-radius:50%;border:1.5px solid rgba(36,33,29,.72);flex:none;background:rgba(255,253,248,.7)}}
.terms p{{margin:0;font-family:'NotoCJK',sans-serif;font-size:var(--terms-font);line-height:1.5;color:rgba(36,33,29,.72);letter-spacing:.15px;white-space:nowrap}}
.terms a{{color:#24211d;text-decoration:none;font-weight:600}}
.home-indicator{{position:absolute;left:50%;bottom:{'9px' if d['phone'] else '12px'};width:{'132px' if d['phone'] else '200px'};height:{'4.5px' if d['phone'] else '6px'};margin-left:{'-66px' if d['phone'] else '-100px'};border-radius:99px;background:rgba(36,33,29,.5);z-index:7}}
</style></head>
<body>
{''.join(screens)}
<script>
const params = new URLSearchParams(location.search);
const theme = params.get('theme') || 'butter';
document.querySelectorAll('.screen').forEach(s => s.classList.toggle('active', s.dataset.theme === theme));
</script>
</body></html>'''

for device, d in DEVICE.items():
    content = html_for(device)
    (DESIGN / d['file']).write_text(content, encoding='utf-8')
    print('wrote', d['file'], len(content))
