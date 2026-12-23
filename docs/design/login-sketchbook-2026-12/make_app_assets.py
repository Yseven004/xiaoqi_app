import re, os
root = r'C:\Users\20833\Desktop\xiaoqi_app'
html = open(os.path.join(root, 'docs/design/login-sketchbook-2026-12/mockups.html'), encoding='utf-8').read()
m = re.search(r'<path id="pi-cloud-shape" d="([^"]+)"', html)
assert m
path = m.group(1)
out = os.path.join(root, 'assets/login')
head = '<?xml version="1.0" encoding="UTF-8"?>\n'
base = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 250" width="300" height="250">\n<path d="{path}" fill="#FFF9F0" stroke="#24211D" stroke-width="4.4" stroke-linejoin="round"/>\n'
def eyes_default():
    return '<g fill="#1F1E22"><ellipse cx="117.5" cy="133" rx="8.2" ry="18.2"/><ellipse cx="183.5" cy="133" rx="8.2" ry="18.2"/></g>\n'
def eyes_happy():
    return '<g fill="none" stroke="#1F1E22" stroke-width="5.2" stroke-linecap="round"><path d="M103 139 C107 124 116 122 123 134"/><path d="M170 139 C174 124 183 122 190 134"/></g>\n'
def eyes_curious():
    sparkle = '<g transform="rotate(8 249 81)"><g transform="translate(236 68) scale(0.65)" fill="#F3C569" stroke="#24211D" stroke-width="2.2" stroke-linejoin="round"><path d="M20 3 C21.2 13 24.5 16.8 35 18 C24.5 19.2 21.2 23 20 33 C18.8 23 15.5 19.2 5 18 C15.5 16.8 18.8 13 20 3 Z"/></g></g>\n'
    return '<g fill="#1F1E22"><ellipse cx="112" cy="137" rx="8" ry="17"/><ellipse cx="187" cy="129" rx="9.2" ry="20" transform="rotate(6 187 129)"/></g>\n' + sparkle
for name, eyes in [('default', eyes_default()), ('happy', eyes_happy()), ('curious', eyes_curious())]:
    open(os.path.join(out, f'pi_login_note_{name}.svg'), 'w', encoding='utf-8').write(head + base + eyes + '</svg>\n')

mail = '''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">
  <circle cx="32" cy="32" r="30" fill="#F7DE9B" stroke="#24211D" stroke-width="2"/>
  <circle cx="32" cy="32" r="26.8" fill="none" stroke="#24211D" stroke-opacity=".24" stroke-width="1.2" stroke-dasharray="2.4 3"/>
  <rect x="14.5" y="20" width="35" height="25" rx="6" fill="none" stroke="#24211D" stroke-width="2.5" stroke-linejoin="round"/>
  <path d="M15.7 21.8 L32 34.4 L48.4 21.8" fill="none" stroke="#24211D" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M44.8 13.8 l5.2 2.4 -2.5 5.2" fill="none" stroke="#E9897C" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
'''
open(os.path.join(out, 'pi_login_mail.svg'), 'w', encoding='utf-8').write(mail)
print('written')
