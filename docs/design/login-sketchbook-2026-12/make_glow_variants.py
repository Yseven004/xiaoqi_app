# Generates optimized rainbow-glow direction studies (phone, tablet portrait, landscape).
# Design-only; no app code.
from pathlib import Path
import math, random, re

ROOT = Path(r'C:\Users\20833\Desktop\xiaoqi_app')
DESIGN = ROOT / 'docs/design/login-sketchbook-2026-12'
MOCK = (DESIGN / 'mockups.html').read_text(encoding='utf-8')
STATUS = re.search(r'<div class="statusbar">.*?</div>', MOCK, re.S).group(0)

DIRECTIONS = {
    'beam': {
        'name': '斜光', 'en': 'PRISM BEAM',
        'desc': '一束斜向的柔光从左上穿过画面；颜色有方向，四角留出奶油纸。',
        'base': 'radial-gradient(120% 85% at 42% 31%, #FFFDF7 0%, #FFF9EC 34%, #FFF4E3 68%, #FFFAEF 100%)',
    },
    'halo': {
        'name': '日晕', 'en': 'HALO BLOOM',
        'desc': '彩虹光收成一个围绕坐标纸的手绘日晕；中心最亮，边缘留白。',
        'base': 'radial-gradient(95% 75% at 50% 42%, #FFFDF8 0%, #FFF8EC 55%, #FFF9EF 100%)',
    },
    'ribbon': {
        'name': '旋光', 'en': 'SPINNING RIBBONS',
        'desc': '几道彩铅光带绕着插画旋转，像被风翻起的彩虹纸条。',
        'base': 'radial-gradient(95% 75% at 50% 42%, #FFFCF4 0%, #FFF6E7 52%, #FFFAEF 100%)',
    },
    'beam5': {
        'name': '五道斜光', 'en': 'FIVE BEAMS',
        'desc': '五道宽虹光带，间隔更舒展，仍然铺满四角。',
        'base': 'radial-gradient(120% 85% at 42% 31%, #FFFDF7 0%, #FFF9EC 34%, #FFF4E3 68%, #FFFAEF 100%)',
    },
    'beam9': {
        'name': '九道斜光', 'en': 'NINE BEAMS',
        'desc': '九道更细的虹光带，间隔更密，整屏覆盖更均匀。',
        'base': 'radial-gradient(120% 85% at 42% 31%, #FFFDF7 0%, #FFF9EC 34%, #FFF4E3 68%, #FFFAEF 100%)',
    },
    'beamsingle': {
        'name': '单色斜光', 'en': 'SINGLE-HUE BEAMS',
        'desc': '每道斜光只取一种粉彩，整体仍然是彩虹色。',
        'base': 'radial-gradient(120% 85% at 42% 31%, #FFFDF7 0%, #FFF9EC 34%, #FFF4E3 68%, #FFFAEF 100%)',
    },
}

DEVICES = {
    'phone': {
        'w': 390, 'h': 844, 'art': 'screens/@phone-art-transparent.png',
        'file': 'glow-phone.html', 'phone': True,
        'controls_css': '''--cta-top:580px;--cta-w:264px;--cta-h:46px;--cta-font:15.5px;--cta-spacing:.8px;
             --email-top:642px;--email-icon:40px;--email-gap:6px;--email-label:11.5px;
             --terms-top:757px;--terms-gap:7px;--terms-font:11.5px;--check:15px;''',
        'beam_center': (195, 385), 'halo_center': (195, 348), 'spin_center': (195, 350),
        'spin_r0': 175, 'spin_step': 27, 'spin_width': 56, 'spin_span': 220,
    },
    'tablet': {
        'w': 800, 'h': 1280, 'art': 'screens/@tablet-art-transparent.png',
        'file': 'glow-tablet.html', 'phone': False,
        'controls_css': '''--cta-top:900px;--cta-w:448px;--cta-h:60px;--cta-font:19.5px;--cta-spacing:1px;
             --email-top:980px;--email-icon:52px;--email-gap:8px;--email-label:13.5px;
             --terms-top:1120.8px;--terms-gap:8px;--terms-font:13.5px;--check:18px;''',
        'beam_center': (400, 585), 'halo_center': (400, 545), 'spin_center': (400, 540),
        'spin_r0': 320, 'spin_step': 50, 'spin_width': 96, 'spin_span': 225,
    },
    'landscape': {
        'w': 1280, 'h': 800, 'art': 'screens/@landscape-art-transparent.png',
        'file': 'glow-landscape.html', 'phone': False,
        'controls_css': '''--cta-top:520px;--cta-w:448px;--cta-h:60px;--cta-font:19.5px;--cta-spacing:1px;
             --email-top:596px;--email-icon:52px;--email-gap:8px;--email-label:13.5px;
             --terms-top:712.2px;--terms-gap:8px;--terms-font:13.5px;--check:18px;''',
        'beam_center': (640, 350), 'halo_center': (640, 280), 'spin_center': (640, 280),
        'spin_r0': 235, 'spin_step': 42, 'spin_width': 82, 'spin_span': 230,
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

def arc_path(cx, cy, rx, ry, a0, a1, seed, jitter=.035, n=30):
    rnd = random.Random(seed)
    pts = []
    for i in range(n+1):
        a = a0 + (a1-a0)*i/n
        jr = 1 + rnd.uniform(-jitter, jitter)
        pts.append((cx+math.cos(a)*rx*jr, cy+math.sin(a)*ry*jr))
    return 'M' + ' L'.join(f'{x:.1f} {y:.1f}' for x, y in pts)

def rough_defs(tag, device, w):
    return f'''<defs>
      <filter id="wash-{tag}-{device}" x="-35%" y="-35%" width="170%" height="170%">
        <feTurbulence type="fractalNoise" baseFrequency="{0.011*390/w:.5f}" numOctaves="3" seed="9" result="n"/>
        <feDisplacementMap in="SourceGraphic" in2="n" scale="{w*0.075:.1f}" xChannelSelector="R" yChannelSelector="G"/>
        <feGaussianBlur stdDeviation="{w*0.014:.1f}"/>
      </filter>
      <filter id="soft-{tag}-{device}" x="-30%" y="-30%" width="160%" height="160%">
        <feTurbulence type="fractalNoise" baseFrequency="{0.016*390/w:.5f}" numOctaves="2" seed="4" result="n"/>
        <feDisplacementMap in="SourceGraphic" in2="n" scale="{w*0.04:.1f}" xChannelSelector="R" yChannelSelector="G"/>
        <feGaussianBlur stdDeviation="{w*0.008:.1f}"/>
      </filter>
      <filter id="rough-{tag}-{device}" x="-25%" y="-25%" width="150%" height="150%">
        <feTurbulence type="fractalNoise" baseFrequency="{0.036*390/w:.5f}" numOctaves="2" seed="6" result="n"/>
        <feDisplacementMap in="SourceGraphic" in2="n" scale="{w*0.009:.1f}" xChannelSelector="R" yChannelSelector="G"/>
      </filter>
    </defs>'''

def stars_and_dots(w, h, device, colors, seed=1):
    rnd = random.Random(seed)
    out = ''
    if device == 'phone':
        pts = [(.11,.16),(.88,.22),(.08,.72),(.9,.62),(.2,.9),(.78,.88),(.94,.44),(.06,.42)]
    elif device == 'tablet':
        pts = [(.10,.12),(.88,.16),(.07,.62),(.92,.58),(.16,.9),(.82,.9),(.93,.36),(.06,.38)]
    else:
        pts = [(.09,.13),(.92,.16),(.06,.68),(.94,.64),(.18,.9),(.82,.9),(.96,.38),(.04,.43),(.38,.08),(.62,.9)]
    for i,(fx,fy) in enumerate(pts):
        c = colors[i % len(colors)]
        r = min(w,h) * (.012 if i%2 else .015)
        out += sparkle(fx*w, fy*h, r*1.6, c, rot=rnd.uniform(-18,18), opacity=.8)
    for _ in range(9):
        x, y = rnd.uniform(.04,.96)*w, rnd.uniform(.06,.94)*h
        out += dot(x, y, min(w,h)*.0045, '#FFF9EA', .75)
    return out

def hatch_group(cx, cy, bw, bh, count, angle, color, width, opacity, seed, filt):
    rnd = random.Random(seed)
    parts = [f'<g fill="none" stroke="{color}" stroke-width="{width}" stroke-linecap="round" opacity="{opacity}" filter="url(#{filt})">']
    a = math.radians(angle)
    for _ in range(count):
        x = cx + rnd.uniform(-bw/2, bw/2)
        y = cy + rnd.uniform(-bh/2, bh/2)
        l = rnd.uniform(.55, 1.0) * min(bw, bh) * .58
        dx, dy = math.cos(a)*l/2, math.sin(a)*l/2
        parts.append(f'<path d="M{x-dx:.1f} {y-dy:.1f} Q{x+rnd.uniform(-2,2):.1f} {y+rnd.uniform(-2,2):.1f} {x+dx:.1f} {y+dy:.1f}"/>')
    parts.append('</g>')
    return ''.join(parts)

def hand_drawn_beams(device, tag, count, single=False):
    """Repeating oblique light bands with paper gaps, drawn like coloured pencil."""
    d = DEVICES[device]; w, h = d['w'], d['h']
    cx, cy = d['beam_center']
    angle = -27
    rad = math.radians(angle)
    projected = w * abs(math.sin(rad)) + h * abs(math.cos(rad))
    span = projected * 1.12
    coverage = 0.50 if single else 0.54
    band = span * coverage / count
    gap = span * (1 - coverage) / (count - 1)
    length = 2.4 * math.hypot(w, h)
    multi = [
        ('#FFE7A6', '#FFD8C1', '#DE9F55', '#E7B54C'),
        ('#FFC9D6', '#DDCBF3', '#D88A9D', '#B699D8'),
        ('#C7EFE2', '#CBE2F9', '#82BFAF', '#8EB5D7'),
        ('#DDCBF3', '#CBE2F9', '#A98FD2', '#8FB7DA'),
        ('#FFD8C1', '#FFE7A6', '#DCA16F', '#E2B04A'),
    ]
    singles = [
        ('#FFE7A6', '#FFF5D6', '#DDAA48'),
        ('#FFC9D6', '#FFE9EE', '#D98FA2'),
        ('#C7EFE2', '#E8FAF4', '#84C1B0'),
        ('#CBE2F9', '#E8F3FD', '#90B6D6'),
        ('#DDCBF3', '#F1EAFC', '#AF93D7'),
    ]
    defs = ['<defs>']
    for i in range(count):
        if single:
            c1, c2, dark = singles[i % len(singles)]
            dark2 = dark
        else:
            c1, c2, dark, dark2 = multi[i % len(multi)]
        defs.append(f'<linearGradient id="beamgrad-{tag}-{i}" x1="0" y1="0" x2="0" y2="1">'
                    f'<stop offset="0" stop-color="{c1}"/><stop offset="1" stop-color="{c2}"/></linearGradient>')
    defs.append('</defs>')
    out = ''.join(defs)
    out += f'<g transform="translate({cx} {cy}) rotate({angle})">'
    sw = max(1.2, w * 0.0032)
    for i in range(count):
        y0 = -span / 2 + i * (band + gap)
        if single:
            c1, c2, dark = singles[i % len(singles)]
            dark2 = dark
        else:
            c1, c2, dark, dark2 = multi[i % len(multi)]
        rnd = random.Random(700 + i * 53 + (0 if device == 'phone' else 11))
        # Soft wash body; keeps the gaps paper-coloured while the bands glow.
        out += (f'<rect x="{-length/2:.1f}" y="{y0:.1f}" width="{length:.1f}" height="{band:.1f}" '
                f'rx="{band*.3:.1f}" fill="url(#beamgrad-{tag}-{i})" opacity=".58" filter="url(#soft-{tag}-{device})"/>')
        # Wobbly coloured-pencil boundary lines.
        out += (f'<rect x="{-length/2:.1f}" y="{y0:.1f}" width="{length:.1f}" height="{band:.1f}" '
                f'rx="{band*.3:.1f}" fill="none" stroke="{dark}" stroke-width="{sw:.2f}" opacity=".34" filter="url(#rough-{tag}-{device})"/>')
        # Long pencil strokes along the band.
        lines = max(4, int(band / 18))
        for j in range(lines):
            yy = y0 + band * rnd.uniform(.10, .90)
            xa = -length * .43 + rnd.uniform(0, length * .1)
            xb = length * .43 - rnd.uniform(0, length * .1)
            ctrl1 = xa + (xb - xa) * .32
            ctrl2 = xa + (xb - xa) * .68
            out += (f'<path d="M{xa:.0f} {yy:.0f} C{ctrl1:.0f} {yy+rnd.uniform(-band*.06,band*.06):.0f} '
                    f'{ctrl2:.0f} {yy+rnd.uniform(-band*.06,band*.06):.0f} {xb:.0f} {yy+rnd.uniform(-band*.03,band*.03):.0f}" '
                    f'fill="none" stroke="{dark if j%3 else dark2}" stroke-width="{sw*rnd.uniform(.7,1.25):.2f}" '
                    f'opacity="{rnd.uniform(.22,.40):.2f}" stroke-linecap="round" filter="url(#rough-{tag}-{device})"/>')
        # Short cross-ticks: the "coloured pencil" tooth.
        ticks = max(8, lines * 2)
        for j in range(ticks):
            xx = rnd.uniform(-length*.40, length*.40)
            yy = y0 + band * rnd.uniform(.16, .84)
            out += (f'<path d="M{xx:.0f} {yy:.0f} l{rnd.uniform(-w*.03,w*.03):.0f} {rnd.uniform(-band*.24,band*.24):.0f}" '
                    f'fill="none" stroke="{dark2 if j%2 else dark}" stroke-width="{sw*rnd.uniform(.6,.95):.2f}" '
                    f'opacity="{rnd.uniform(.16,.32):.2f}" stroke-linecap="round" filter="url(#rough-{tag}-{device})"/>')
        # Paper-coloured highlight strokes.
        for j in range(2):
            yy = y0 + band * rnd.uniform(.25, .75)
            out += (f'<path d="M{-length*.38:.0f} {yy:.0f} Q0 {yy+rnd.uniform(-band*.12,band*.12):.0f} {length*.38:.0f} {yy:.0f}" '
                    f'fill="none" stroke="#FFFDF8" stroke-width="{sw*rnd.uniform(1.0,1.7):.2f}" '
                    f'opacity="{rnd.uniform(.22,.40):.2f}" stroke-linecap="round" filter="url(#rough-{tag}-{device})"/>')
    out += '</g>'
    # Loose screen-space pencil marks and stars, kept away from the control stack.
    out += hatch_group(w*.11, h*.10, w*.16, h*.10, 8, -18, '#E5A85A', max(1.2, w*.0034), .28, 51, f'rough-{tag}')
    out += hatch_group(w*.90, h*.88, w*.15, h*.10, 7, -22, '#DDA8B8', max(1.2, w*.0034), .26, 53, f'rough-{tag}')
    out += stars_and_dots(w, h, device, ['#F3C569', '#F19C90', '#FFF7E7'], seed=31)
    return out

def bg_svg(theme, device):
    d = DEVICES[device]; w,h = d['w'], d['h']
    tag = f'{theme}-{device}'
    defs = rough_defs(tag, device, w)
    body = ''
    if theme in ('beam5', 'beam9', 'beamsingle'):
        count = {'beam5': 5, 'beam9': 9, 'beamsingle': 7}[theme]
        body += hand_drawn_beams(device, tag, count, single=(theme == 'beamsingle'))
    elif theme == 'beam':
        cx, cy = d['beam_center']
        bw = min(w,h)*.92
        L = 3.4*max(w,h)
        colors = ['#FFE8A8', '#FFD8C1', '#FFCCD9', '#DECDF3', '#CBE2F9', '#C7EFE2']
        # Across-band soft gradient, then broad painted strokes for hand-made texture.
        grad = ''.join(f'<stop offset="{i/(len(colors)-1):.3f}" stop-color="{c}"/>' for i,c in enumerate(colors))
        body += f'<defs><linearGradient id="beamgrad-{tag}" x1="0" y1="0" x2="0" y2="1">{grad}</linearGradient></defs>'
        body += f'<g transform="translate({cx} {cy}) rotate(-28)">'
        body += f'<rect x="{-L/2:.1f}" y="{-bw/2:.1f}" width="{L:.1f}" height="{bw:.1f}" rx="{bw*.25:.1f}" fill="url(#beamgrad-{tag})" opacity=".82" filter="url(#soft-{tag})"/>'
        # Broad hand-painted ribbons layered inside the beam.
        step = bw/6
        for i,c in enumerate(colors):
            y = -bw/2 + step*(i+.5)
            body += f'<rect x="{-L*.46:.1f}" y="{y-step*.46:.1f}" width="{L*.92:.1f}" height="{step*.92:.1f}" rx="{step*.46:.1f}" fill="{c}" opacity=".28" filter="url(#wash-{tag})"/>'
        # Paper-coloured highlights and pencil rays along the beam.
        body += f'<rect x="{-L*.42:.1f}" y="{-bw*.115:.1f}" width="{L*.84:.1f}" height="{bw*.23:.1f}" rx="{bw*.12:.1f}" fill="#FFFDF8" opacity=".42" filter="url(#soft-{tag})"/>'
        body += f'<g fill="none" stroke-linecap="round" filter="url(#rough-{tag})">'
        rnd = random.Random(41)
        for i in range(16):
            c = colors[i % len(colors)]
            y = -bw*.44 + (bw*.88)*rnd.random()
            x0 = -L*.38 + rnd.uniform(0, L*.14)
            x1 = L*.30 + rnd.uniform(0, L*.12)
            body += f'<path d="M{x0:.0f} {y:.0f} C{x0+(x1-x0)*.3:.0f} {y+rnd.uniform(-10,10):.0f} {x0+(x1-x0)*.7:.0f} {y+rnd.uniform(-10,10):.0f} {x1:.0f} {y+rnd.uniform(-5,5):.0f}" stroke="{c}" stroke-width="{max(1.2,w*.0034):.1f}" opacity=".42"/>'
        body += '</g>'
        body += '</g>'
        # screen-space corner marks
        body += hatch_group(w*.11, h*.12 if device!='landscape' else h*.84, w*.18, h*.14, 8, -25, '#E5A44C', max(1.2,w*.0034), .28, 5, f'rough-{tag}')
        body += hatch_group(w*.9, h*.84 if device!='landscape' else h*.18, w*.16, h*.12, 7, -31, '#8DBFAF', max(1.2,w*.0034), .26, 7, f'rough-{tag}')
        body += stars_and_dots(w, h, device, ['#F3C569', '#F19C90', '#FFF7E7'], seed=3)
    elif theme == 'halo':
        cx, cy = d['halo_center']
        R = min(w,h)*.58
        rings = [
            (1.17, '#DCCBF2', .30),
            (1.04, '#C9E1FA', .34),
            (0.91, '#C6EEE1', .38),
            (0.78, '#FFD9DE', .40),
            (0.65, '#FFE7AE', .45),
            (0.53, '#FFF8E8', .58),
            (0.36, '#FFFDF8', .72),
        ]
        for rr, c, op in rings:
            body += f'<ellipse cx="{cx}" cy="{cy}" rx="{R*rr:.1f}" ry="{R*rr*.93:.1f}" fill="{c}" opacity="{op}" filter="url(#wash-{tag})"/>'
        # hand-drawn concentric pencil rings
        body += f'<g fill="none" stroke-linecap="round" filter="url(#rough-{tag})">'
        for i,(rr, c, op) in enumerate([(1.12,'#C9A6E3',.25),(0.97,'#8FB8DC',.28),(0.82,'#E99AA8',.30),(0.68,'#E7B64C',.30)]):
            body += f'<path d="{arc_path(cx, cy, R*rr, R*rr*.93, math.radians(188+i*58), math.radians(432+i*58), 50+i, jitter=.025)}" stroke="{c}" stroke-width="{max(1.3,w*.0042):.1f}" opacity="{op}"/>'
        body += '</g>'
        # a ring of short pencil rays
        body += f'<g fill="none" stroke-linecap="round" opacity=".28" filter="url(#rough-{tag})">'
        rnd = random.Random(12)
        for i in range(30):
            a = 2*math.pi*i/30 + rnd.uniform(-.03,.03)
            r0 = R*rnd.uniform(.86,.95)
            r1 = r0 + R*rnd.uniform(.07,.15)
            body += f'<path d="M{cx+math.cos(a)*r0:.1f} {cy+math.sin(a)*r0*.93:.1f} L{cx+math.cos(a)*r1:.1f} {cy+math.sin(a)*r1*.93:.1f}" stroke="{["#E6B24C","#E89BAA","#9CCFBF","#9CB9D9","#BBA2DB"][i%5]}" stroke-width="{max(1,w*.003):.1f}"/>'
        body += '</g>'
        body += hatch_group(w*.11, h*.14, w*.15, h*.11, 7, -27, '#D9B6E4', max(1.2,w*.0034), .24, 11, f'rough-{tag}')
        body += hatch_group(w*.9, h*.86, w*.15, h*.11, 7, -30, '#E7A9B5', max(1.2,w*.0034), .24, 13, f'rough-{tag}')
        body += stars_and_dots(w, h, device, ['#F3C569', '#F19C90', '#FFF7E7'], seed=8)
    else:  # ribbon
        cx, cy = d['spin_center']
        r0 = d['spin_r0']; step = d['spin_step']; span = math.radians(d['spin_span'])
        colors = ['#FFE6A5', '#FFCEDB', '#C7EEE1', '#C9E1FA', '#DDCBF3', '#FFD8C2']
        body += f'<g fill="none" stroke-linecap="round" filter="url(#soft-{tag})">'
        for i,c in enumerate(colors):
            start = math.radians(150 + i*34)
            rr = r0 + i*step
            body += f'<path d="{arc_path(cx, cy, rr, rr*.92, start, start+span, 30+i, jitter=.025)}" stroke="{c}" stroke-width="{d["spin_width"]:.1f}" opacity=".48"/>'
        body += '</g>'
        # hand-drawn pencil edges and fibres inside each ribbon
        body += f'<g fill="none" stroke-linecap="round" filter="url(#rough-{tag})">'
        dark = ['#E5B34B', '#E49AA8', '#8FC8B7', '#94B6D8', '#B39BD7', '#E6AE91']
        for i,c in enumerate(dark):
            start = math.radians(150 + i*34)
            rr = r0 + i*step
            for off, op, sw in [(-d['spin_width']*.31,.34,1.7), (0,.22,2.2), (d['spin_width']*.31,.34,1.7)]:
                body += f'<path d="{arc_path(cx, cy, rr+off, (rr+off)*.92, start, start+span, 70+i, jitter=.02)}" stroke="{c}" stroke-width="{max(sw, w*.003):.1f}" opacity="{op}"/>'
        # loose pencil fibres
        rnd = random.Random(77)
        for i in range(12):
            rr = r0 + rnd.randint(0, len(colors)-1)*step + rnd.uniform(-step*.3, step*.3)
            a0 = math.radians(rnd.uniform(165, 300))
            a1 = a0 + math.radians(rnd.uniform(8, 25))
            body += f'<path d="{arc_path(cx, cy, rr, rr*.92, a0, a1, 100+i, jitter=.015)}" stroke="{["#E6B24C","#E89BAA","#9CCFBF","#9CB9D9","#BBA2DB"][i%5]}" stroke-width="{max(1.2,w*.0035):.1f}" opacity=".38"/>'
        body += '</g>'
        # calm cream halo behind the central art; keeps title and grid readable
        body += f'<ellipse cx="{cx}" cy="{cy}" rx="{min(w,h)*.30:.1f}" ry="{min(w,h)*.28:.1f}" fill="#FFFDF7" opacity=".38" filter="url(#soft-{tag})"/>'
        body += hatch_group(w*.1, h*.87, w*.14, h*.1, 6, -27, '#DFB0DE', max(1.2,w*.0034), .22, 15, f'rough-{tag}')
        body += stars_and_dots(w, h, device, ['#F3C569', '#F19C90', '#FFF7E7'], seed=18)
    return (f'<svg class="bg-layer" viewBox="0 0 {w} {h}" width="{w}" height="{h}" aria-hidden="true" xmlns="http://www.w3.org/2000/svg">'
            f'{defs}{body}</svg>')

def html_for(device):
    d = DEVICES[device]; w,h = d['w'], d['h']
    screens = []
    for theme, t in DIRECTIONS.items():
        screens.append(f'''<div class="screen theme-{theme}" data-theme="{theme}" style="width:{w}px;height:{h}px;background:{t['base']};{d['controls_css']}">
  {bg_svg(theme, device)}
  <img class="art" src="{d['art']}" alt="">
  {STATUS}
  <button class="primary" type="button"><span>输入邀请码</span></button>
  <button class="email-entry" type="button" aria-label="用邮箱登录"><img src="../../../assets/login/pi_login_mail.svg" alt=""><span class="label">用邮箱登录</span></button>
  <div class="terms"><span class="checkbox" aria-hidden="true"></span><p>我已阅读并同意<a href="#">《用户协议》</a>和<a href="#">《隐私政策》</a></p></div>
  <div class="home-indicator"></div>
</div>''')
    return f'''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width={w}, initial-scale=1">
<title>π 登录 · 彩虹光晕方向</title>
<style>
@font-face{{font-family:'NotoCJK';src:url('../../../assets/fonts/NotoSansCJKsc-Regular.otf') format('opentype');font-display:block}}
*{{box-sizing:border-box}}
html,body{{margin:0;padding:0;background:#e9e3d7}}
body{{font-family:'NotoCJK',sans-serif;color:#24211d;-webkit-font-smoothing:antialiased;text-rendering:geometricPrecision}}
.screen{{position:relative;overflow:hidden;isolation:isolate;display:none}}
.screen.active{{display:block}}
.bg-layer{{position:absolute;inset:0;z-index:1;display:block}}
.art{{position:absolute;inset:0;width:100%;height:100%;z-index:2;display:block;object-fit:fill}}
.screen::after{{content:"";position:absolute;inset:0;z-index:3;pointer-events:none;opacity:.25;mix-blend-mode:multiply;
  background-image:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='220' height='220'><filter id='n'><feTurbulence type='fractalNoise' baseFrequency='.82' numOctaves='2' stitchTiles='stitch'/><feColorMatrix type='saturate' values='0'/></filter><rect width='220' height='220' filter='url(%23n)' opacity='.22'/></svg>");
  background-size:260px 260px}}
.statusbar{{position:absolute;top:0;left:0;right:0;height:44px;display:flex;align-items:center;justify-content:space-between;padding:0 28px;z-index:8;font-weight:600;font-size:14.5px;color:#24211d}}
.status-icons{{display:flex;align-items:center;gap:7px;height:18px}}
.status-icons svg{{display:block;height:16px;width:auto;color:#24211d}}
.primary{{position:absolute;left:50%;top:var(--cta-top);width:var(--cta-w);height:var(--cta-h);transform:translateX(-50%);z-index:5;border:0;border-radius:999px;background:#171614;color:#fffdf8;font-family:'NotoCJK',sans-serif;font-weight:600;font-size:var(--cta-font);letter-spacing:var(--cta-spacing);display:flex;align-items:center;justify-content:center;box-shadow:0 12px 26px rgba(44,34,22,.18)}}
.email-entry{{position:absolute;left:50%;top:var(--email-top);transform:translateX(-50%);z-index:5;border:0;background:none;padding:0;display:flex;flex-direction:column;align-items:center;gap:var(--email-gap)}}
.email-entry img{{display:block;width:var(--email-icon);height:var(--email-icon)}}
.email-entry .label{{font-family:'NotoCJK',sans-serif;font-size:var(--email-label);line-height:1.2;color:rgba(36,33,29,.78);letter-spacing:.35px}}
.terms{{position:absolute;left:24px;right:24px;top:var(--terms-top);z-index:5;display:flex;align-items:center;justify-content:center;gap:var(--terms-gap)}}
.terms .checkbox{{width:var(--check);height:var(--check);border-radius:50%;border:1.5px solid rgba(36,33,29,.72);flex:none;background:rgba(255,253,248,.7)}}
.terms p{{margin:0;font-family:'NotoCJK',sans-serif;font-size:var(--terms-font);line-height:1.5;color:rgba(36,33,29,.72);letter-spacing:.15px;white-space:nowrap}}
.terms a{{color:#24211d;text-decoration:none;font-weight:600}}
.home-indicator{{position:absolute;left:50%;bottom:{'9px' if d['phone'] else '12px'};width:{'132px' if d['phone'] else '200px'};height:{'4.5px' if d['phone'] else '6px'};margin-left:{'-66px' if d['phone'] else '-100px'};border-radius:99px;background:rgba(36,33,29,.5);z-index:7}}
.art-only .primary,.art-only .email-entry,.art-only .terms,.art-only .statusbar,.art-only .home-indicator{{display:none}}
</style></head>
<body>
{''.join(screens)}
<script>
const params = new URLSearchParams(location.search);
const theme = params.get('theme') || 'beam';
document.querySelectorAll('.screen').forEach(s => s.classList.toggle('active', s.dataset.theme === theme));
if (params.get('art') === '1') {{
  document.querySelectorAll('.screen').forEach(s => s.classList.add('art-only'));
}}
</script>
</body></html>'''

for device, d in DEVICES.items():
    (DESIGN / d['file']).write_text(html_for(device), encoding='utf-8')
    print('wrote', d['file'])
