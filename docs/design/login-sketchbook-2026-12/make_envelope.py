from pathlib import Path
p = Path(r'C:\Users\20833\Desktop\xiaoqi_app\assets\login\pi_login_envelope.svg')
p.write_text('''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">
  <rect x="2.6" y="5.4" width="18.8" height="13.2" rx="3" fill="none" stroke="#24211D" stroke-width="1.6" stroke-linejoin="round"/>
  <path d="M3.7 7.1 L12 13 L20.3 7.1" fill="none" stroke="#24211D" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
''', encoding='utf-8')
for name in ['pi_login_world_lossless.webp']:
    q = Path(r'C:\Users\20833\Desktop\xiaoqi_app\assets\login') / name
    if q.exists(): q.unlink()
print('ok')
