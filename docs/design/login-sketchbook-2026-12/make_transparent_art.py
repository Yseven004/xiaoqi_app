from pathlib import Path
import re
root = Path(r'C:\Users\20833\Desktop\xiaoqi_app')
design = root / 'docs/design/login-sketchbook-2026-12'
mock = (design / 'mockups.html').read_text(encoding='utf-8')
defs = re.search(r'<svg class="defs"[^>]*>(.*?)</svg>', mock, re.S).group(1)
world = re.search(r'<svg class="world-svg" viewBox="0 0 390 844"[^>]*>(.*?)</svg>', mock, re.S).group(1)

tablet_html = (design / 'tablet-login.html').read_text(encoding='utf-8')
tdefs = re.search(r'<svg class="defs"[^>]*>(.*?)</svg>', tablet_html, re.S).group(1)
tart = re.search(r'<svg class="tablet-world" viewBox="0 0 800 1280"[^>]*>(.*?)</svg>', tablet_html, re.S).group(1)

head = '''<!doctype html>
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
'''
phone = head + '<svg class="defs" xmlns="http://www.w3.org/2000/svg">' + defs + '</svg>\n<svg class="art" width="390" height="844" viewBox="0 0 390 844" xmlns="http://www.w3.org/2000/svg">' + world + '</svg></body></html>'
tablet = head + '<svg class="defs" xmlns="http://www.w3.org/2000/svg">' + tdefs + '</svg>\n<svg class="art" width="800" height="1280" viewBox="0 0 800 1280" xmlns="http://www.w3.org/2000/svg">' + tart + '</svg></body></html>'
(design / 'phone-art-transparent.html').write_text(phone, encoding='utf-8')
(design / 'tablet-art-transparent.html').write_text(tablet, encoding='utf-8')
print('written', len(phone), len(tablet))
