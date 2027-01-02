from pathlib import Path
import re

p = Path('assets/skin/vector/eq.svg')
s = p.read_text()

glyphs = {
    'E': ['M0 0H5', 'M0 0V7', 'M0 3.5H4', 'M0 7H5'],
    'Q': ['M1 0H4L5 1V6L4 7H1L0 6V1Z', 'M3 5L5 7'],
    'U': ['M0 0V5Q0 7 2.5 7Q5 7 5 5V0'],
    'A': ['M0 7L2.5 0L5 7', 'M1 4.5H4'],
    'L': ['M0 0V7H5'],
    'I': ['M2.5 0V7'],
    'Z': ['M0 0H5L0 7H5'],
    'R': ['M0 7V0H3Q5 0 5 2Q5 4 3 4H0', 'M3 4L5 7'],
}

text = 'EQUALIZER'
x = 113.0
out = ['<g id="eq_title_text" fill="none" stroke="#d7d7dd" stroke-width="1.0" stroke-linecap="square">']
out.append('<path d="M0 0" stroke="none"/>')
for i, ch in enumerate(text):
    gx = x + i * 7.0
    out.append(f'<g transform="translate({gx:.2f} 0)">')
    for seg in glyphs[ch]:
        out.append(f'<path d="{seg}"/>')
    out.append('</g>')
out.append('</g>')

s = re.sub(r'<g id="eq_title_text".*?</g>', ''.join(out), s, flags=re.S)
p.write_text(s)
print('stroke title')
