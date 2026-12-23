from pathlib import Path
import re
root = Path(r'C:\Users\20833\Desktop\xiaoqi_app')
design = root / 'docs/design/login-sketchbook-2026-12'
src = (design / 'mockups.html').read_text(encoding='utf-8')

defs = re.search(r'<svg class="defs"[^>]*>(.*?)</svg>', src, re.S).group(1)
world = re.search(r'<svg class="world-svg" viewBox="0 0 390 844"[^>]*>(.*?)</svg>', src, re.S).group(1)
central_start = world.index('<g>')
central_end = world.index('<!-- study tools')
central = world[central_start:central_end]
status = re.search(r'<div class="statusbar">.*?</div>', src, re.S).group(0)

css = '''
@font-face{font-family:'WenKai';src:url('../../../assets/fonts/LXGWWenKai-Regular.ttf') format('truetype');font-display:block}
@font-face{font-family:'NotoCJK';src:url('../../../assets/fonts/NotoSansCJKsc-Regular.otf') format('opentype');font-display:block}
@font-face{font-family:'Tinos';src:url('../../../assets/fonts/Tinos-Italic.ttf') format('truetype');font-style:italic;font-display:block}
:root{--ink:#24211d;--paper:#fffefc;--butter:#f7de9b;--blue:#517398}
*{box-sizing:border-box}
html,body{margin:0;padding:0;background:#e9e3d7}
body{font-family:'NotoCJK','Microsoft YaHei',sans-serif;color:var(--ink);-webkit-font-smoothing:antialiased;text-rendering:geometricPrecision}
button{font:inherit;color:inherit}
.tablet{position:relative;width:800px;height:1280px;overflow:hidden;background:var(--paper);isolation:isolate}
.tablet::after{content:"";position:absolute;inset:0;z-index:30;pointer-events:none;opacity:.28;mix-blend-mode:multiply;
  background-image:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='220' height='220'><filter id='n'><feTurbulence type='fractalNoise' baseFrequency='.82' numOctaves='2' stitchTiles='stitch'/><feColorMatrix type='saturate' values='0'/></filter><rect width='220' height='220' filter='url(%23n)' opacity='.22'/></svg>");
  background-size:260px 260px}
.tablet-world{position:absolute;left:0;top:0;width:800px;height:1280px;z-index:1;display:block;overflow:hidden}
.statusbar{position:absolute;top:0;left:0;right:0;height:44px;display:flex;align-items:center;justify-content:space-between;padding:0 30px;z-index:8;font-weight:600;font-size:14.5px;letter-spacing:.1px}
.statusbar .time{padding-top:1px}
.status-icons{display:flex;align-items:center;gap:7px;height:18px}
.status-icons svg{display:block;height:16px;width:auto;color:var(--ink)}
.primary{position:absolute;left:130px;top:900px;width:540px;height:72px;z-index:4;border:0;border-radius:999px;background:#171614;color:#fffdf8;font-family:'NotoCJK',sans-serif;font-weight:600;font-size:23px;letter-spacing:1.4px;display:flex;align-items:center;justify-content:center;box-shadow:0 14px 30px rgba(44,34,22,.17),0 1px 0 rgba(255,255,255,.06) inset}
.email-entry{position:absolute;left:50%;top:990px;width:220px;margin-left:-110px;z-index:4;border:0;background:none;padding:0;display:flex;flex-direction:column;align-items:center;gap:9px}
.email-entry img{display:block;width:64px;height:64px}
.email-entry .label{font-family:'NotoCJK',sans-serif;font-size:15.5px;line-height:1.2;color:rgba(36,33,29,.74);letter-spacing:.4px}
.terms{position:absolute;left:80px;right:80px;top:1124px;z-index:4;display:flex;align-items:center;justify-content:center;gap:8px}
.terms .checkbox{width:18px;height:18px;border-radius:50%;border:1.7px solid rgba(36,33,29,.72);flex:none;background:rgba(255,253,248,.7)}
.terms p{margin:0;font-family:'NotoCJK',sans-serif;font-size:13.5px;line-height:1.5;color:rgba(36,33,29,.72);letter-spacing:.2px;white-space:nowrap}
.terms a{color:var(--ink);text-decoration:none;font-weight:600}
.home-indicator{position:absolute;left:50%;bottom:12px;width:200px;height:6px;margin-left:-100px;border-radius:99px;background:rgba(36,33,29,.5);z-index:7}
.sheet-en{font-family:'Ink Free','Segoe Print',cursive;fill:#24211d}
.sheet-cn{font-family:'WenKai','KaiTi',serif;fill:#24211d}
.sheet-note{font-family:'Ink Free','Segoe Print',cursive;fill:#517398}
.pi-glyph{font-family:'WenKai','NotoSerif',serif;letter-spacing:0;font-size:.94em;display:inline-block}
.defs{position:absolute;width:0;height:0;overflow:hidden}
.art-only .primary,.art-only .email-entry,.art-only .terms,.art-only .statusbar,.art-only .home-indicator{display:none}
'''

tools = '''
        <!-- tools: same family as the phone composition, spread across the larger paper -->
        <use href="#prop-graph" x="31" y="57" width="128" height="124" transform="rotate(-8 95 119)"/>
        <use href="#prop-plane" x="303" y="54" width="114" height="84" transform="rotate(-12 360 96)"/>
        <use href="#prop-book" x="594" y="53" width="142" height="132" transform="rotate(8 665 119)"/>
        <use href="#prop-ruler" x="23" y="343" width="221" height="54" transform="rotate(78 134 370)"/>
        <use href="#prop-dna" x="639" y="268" width="78" height="170" transform="rotate(10 678 353)"/>
        <use href="#prop-setsquare" x="78" y="566" width="139" height="136" transform="rotate(-13 147 634)"/>
        <use href="#prop-molecule" x="601" y="555" width="99" height="95" transform="rotate(-12 651 603)"/>
        <use href="#prop-pencil" x="216" y="790" width="207" height="48" transform="rotate(-14 319 814)"/>
        <use href="#prop-eraser" x="418" y="804" width="85" height="58" transform="rotate(20 460 833)"/>
        <use href="#prop-bookstack" x="10" y="982" width="140" height="106" transform="rotate(-7 80 1035)"/>
        <use href="#prop-flask" x="661" y="973" width="88" height="124" transform="rotate(-5 705 1035)"/>
        <!-- small marks -->
        <use href="#doodle-sparkle" x="628" y="181" width="22" height="22" color="#f5bdc8" transform="rotate(8 639 192)"/>
        <use href="#doodle-star" x="205" y="738" width="21" height="21" color="#f3c569" transform="rotate(-14 215 748)"/>
        <use href="#doodle-star" x="557" y="721" width="22" height="22" color="#f19c90" transform="rotate(10 568 732)"/>
        <use href="#doodle-sparkle" x="549" y="947" width="24" height="24" color="#9ed6c5" transform="rotate(-8 561 959)"/>
        <use href="#doodle-star" x="137" y="1192" width="18" height="18" color="#f3c569" transform="rotate(14 146 1201)"/>
        <g fill="#e9897c" opacity=".7"><circle cx="52" cy="205" r="3"/><circle cx="747" cy="470" r="3"/><circle cx="752" cy="858" r="2.8"/><circle cx="48" cy="955" r="2.8"/></g>
        <g fill="#8ccdbb"><circle cx="240" cy="1122" r="2.6"/><circle cx="602" cy="1190" r="2.6"/></g>
        <g fill="#24211d" opacity=".42"><circle cx="74" cy="56" r="1.5"/><circle cx="722" cy="56" r="1.5"/><circle cx="423" cy="215" r="1.4"/></g>
'''

html = '''<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=800, initial-scale=1">
<title>π 登录 · 平板整屏提案 04</title>
<style>''' + css + '''</style>
</head>
<body>
<div class="tablet">
  <svg class="defs" aria-hidden="true" xmlns="http://www.w3.org/2000/svg">''' + defs + '''</svg>
  <svg class="tablet-world" viewBox="0 0 800 1280" aria-hidden="true" xmlns="http://www.w3.org/2000/svg">
    <g transform="translate(66 -65) scale(1.7)">
''' + central + '''
    </g>
''' + tools + '''
  </svg>
  ''' + status + '''
  <button class="primary" type="button"><span>输入邀请码</span></button>
  <button class="email-entry" type="button" aria-label="用邮箱登录">
    <img src="../../../assets/login/pi_login_mail.svg" alt="">
    <span class="label">用邮箱登录</span>
  </button>
  <div class="terms">
    <span class="checkbox" aria-hidden="true"></span>
    <p>我已阅读并同意<a href="#">《用户协议》</a>和<a href="#">《隐私政策》</a></p>
  </div>
  <div class="home-indicator"></div>
</div>
<script>
  if (new URLSearchParams(location.search).get('art') === '1') {
    document.querySelector('.tablet').classList.add('art-only');
  }
</script>
</body>
</html>
'''
(design / 'tablet-login.html').write_text(html, encoding='utf-8')
print('wrote tablet-login.html', len(html))
