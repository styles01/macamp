from pathlib import Path
import re
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

svg = Path('/Users/clawdio/workspace/macamp/assets/skin/vector/eq.svg')
s = svg.read_text()

font = TTFont('/System/Library/Fonts/Supplemental/Arial Bold.ttf')
gs = font.getGlyphSet()
upm = font['head'].unitsPerEm
scale = 7.2 / upm

cmap = font.getBestCmap()
labels = [
    ('PREAMP', 27.0), ('60', 79.0), ('170', 97.0), ('310', 115.0),
    ('600', 133.0), ('1K', 151.0), ('3K', 169.0), ('6K', 187.0),
    ('12K', 205.0), ('14K', 223.0), ('16K', 241.0),
]
out = ['<g id="eq_labels">']
for text, cx in labels:
    names = [cmap[ord(ch)] for ch in text]
    # measure in font units then convert
    width = sum(gs[name].width for name in names) * scale
    pen = SVGPathPen(gs)
    xoff = cx - width / 2.0
    for name in names:
        glyph = gs[name]
        tp = TransformPen(pen, (scale, 0, 0, -scale, xoff, 108.0))
        glyph.draw(tp)
        xoff += glyph.width * scale
    out.append(f'<path d="{pen.getCommands()}" fill="#d7d7dd"/>')
out.append('</g>')
group = ''.join(out)

start = s.find('<g id="eq_labels">')
end = s.find('<rect x="10" y="112"', start)
if start < 0 or end < 0:
    raise SystemExit('label group not found')
s2 = s[:start] + group + '\n' + s[end:]
svg.write_text(s2)
print('rebuilt labels:', len(group), 'chars')
