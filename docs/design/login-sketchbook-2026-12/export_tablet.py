from PIL import Image
from pathlib import Path
root = Path(r'C:\Users\20833\Desktop\xiaoqi_app\docs\design\login-sketchbook-2026-12')
src = root / 'screens/tablet-proposal-04.png'
im = Image.open(src).convert('RGB')
im.save(root / 'export/07-tablet-fullscreen.png')
im.resize((1080, 1728), Image.LANCZOS).save(root / 'screens/tablet-proposal-04-1080.png')
print(im.size)
