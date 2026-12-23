from pathlib import Path
import re
ROOT = Path(r'C:\Users\20833\Desktop\xiaoqi_app')
DESIGN = ROOT / 'docs/design/login-sketchbook-2026-12'
html = (DESIGN / 'tablet-login.html').read_text(encoding='utf-8')
defs = re.search(r'<svg class="defs"[^>]*>(.*?)</svg>', html, re.S).group(1)
seg = html.split('<g transform="translate(66 -65) scale(1.7)">', 1)[1].split('<!-- tools', 1)[0]
temp = seg.strip()
temp = temp[:temp.rfind('</g>')].rstrip()  # drop the outer closing tag
central = temp
assert central.startswith('<g>') and central.endswith('</g>'), (central[:30], central[-30:])

tools = '''
        <!-- landscape arrangement: same vertical order as portrait (title above sheet, pencil/eraser below, books/flask bottom corners) -->
        <use href="#prop-graph" x="44" y="52" width="140" height="136" transform="rotate(-8 114 120)"/>
        <use href="#prop-plane" x="286" y="50" width="126" height="94" transform="rotate(-12 349 97)"/>
        <use href="#prop-book" x="1056" y="50" width="156" height="145" transform="rotate(8 1134 122)"/>
        <use href="#prop-ruler" x="28" y="212" width="232" height="56" transform="rotate(78 144 240)"/>
        <use href="#prop-dna" x="1092" y="166" width="80" height="174" transform="rotate(10 1132 253)"/>
        <use href="#prop-setsquare" x="102" y="340" width="150" height="148" transform="rotate(-13 177 414)"/>
        <use href="#prop-molecule" x="1036" y="355" width="110" height="106" transform="rotate(-12 1091 408)"/>
        <use href="#prop-pencil" x="454" y="458" width="196" height="46" transform="rotate(-14 552 481)"/>
        <use href="#prop-eraser" x="670" y="466" width="84" height="56" transform="rotate(20 712 494)"/>
        <use href="#prop-bookstack" x="44" y="612" width="156" height="118" transform="rotate(-7 122 671)"/>
        <use href="#prop-flask" x="1082" y="600" width="96" height="136" transform="rotate(-5 1130 668)"/>
        <use href="#doodle-sparkle" x="829" y="252" width="24" height="24" color="#f5bdc8" transform="rotate(8 841 264)"/>
        <use href="#doodle-star" x="360" y="176" width="22" height="22" color="#f3c569" transform="rotate(-14 371 187)"/>
        <use href="#doodle-star" x="910" y="316" width="22" height="22" color="#f19c90" transform="rotate(10 921 327)"/>
        <use href="#doodle-sparkle" x="1048" y="512" width="22" height="22" color="#9ed6c5" transform="rotate(-8 1059 523)"/>
        <use href="#doodle-star" x="230" y="548" width="20" height="20" color="#f3c569" transform="rotate(14 240 558)"/>
        <g fill="#e9897c" opacity=".7"><circle cx="236" cy="282" r="3"/><circle cx="1198" cy="340" r="3"/><circle cx="1214" cy="752" r="2.8"/><circle cx="256" cy="754" r="2.8"/></g>
        <g fill="#8ccdbb"><circle cx="880" cy="566" r="2.6"/><circle cx="1000" cy="760" r="2.6"/></g>
        <g fill="#24211d" opacity=".42"><circle cx="620" cy="24" r="1.5"/><circle cx="1260" cy="20" r="1.5"/><circle cx="282" cy="640" r="1.4"/></g>
'''

art = f'''
<svg class="art" width="1280" height="800" viewBox="0 0 1280 800" xmlns="http://www.w3.org/2000/svg">
  <g transform="translate(406 -132) scale(1.2)">
{central}
  </g>
{tools}
</svg>'''

page = '''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<style>
@font-face{font-family:'WenKai';src:url('../../../assets/fonts/LXGWWenKai-Regular.ttf') format('truetype');font-display:block}
@font-face{font-family:'NotoCJK';src:url('../../../assets/fonts/NotoSansCJKsc-Regular.otf') format('opentype');font-display:block}
@font-face{font-family:'Tinos';src:url('../../../assets/fonts/Tinos-Italic.ttf') format('truetype');font-style:italic;font-display:block}
html,body{margin:0;padding:0;background:transparent}
.defs{position:absolute;width:0;height:0;overflow:hidden}
.sheet-en{font-family:'Ink Free','Segoe Print',cursive;fill:#24211d}
.sheet-cn{font-family:'WenKai','KaiTi',serif;fill:#24211d}
.sheet-note{font-family:'Ink Free','Segoe Print',cursive;fill:#517398}
.pi-glyph{font-family:'WenKai','NotoSerif',serif;letter-spacing:0;font-size:.94em;display:inline-block}
svg.art{display:block}
</style></head><body>
<svg class="defs" xmlns="http://www.w3.org/2000/svg">''' + defs + '''</svg>
''' + art + '''
</body></html>'''
(DESIGN / 'landscape-art-transparent.html').write_text(page, encoding='utf-8')
print('wrote landscape-art-transparent.html', len(page), 'central chars', len(central))
