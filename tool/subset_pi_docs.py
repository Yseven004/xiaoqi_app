"""Build the two OFL document fonts from the official Adobe CN OTF release.
Usage: python tool/subset_pi_docs.py <directory containing Regular.otf, Bold.otf, OFL.txt>
Requires fonttools. No network access. Original names are reserved.
"""
from pathlib import Path
import sys
from fontTools import subset
from fontTools.ttLib import TTFont

root = Path(__file__).resolve().parents[1] / "xiaoqi_harness/genkit_server/pi_resources"
source = Path(sys.argv[1])
dst = root / 'fonts'
dst.mkdir(exist_ok=True)
(dst / "OFL.txt").write_bytes((source / "OFL.txt").read_bytes())
chars = set(range(32, 127)) | set(map(ord, 'π摘要参阅图。，“”、　·，›‹→实现依据点按查看步骤'))
for file in (root / "lib").rglob("*.dart"):
    if file.name != 'memory.dart':
        chars.update(map(ord, file.read_text(encoding="utf-8")))
for weight in ("Regular", "Bold"):
    font = TTFont(source / f"{weight}.otf")
    print(weight, font["name"].getDebugName(5),len(chars))
    sub = subset.Subsetter()
    sub.populate(unicodes=chars)
    sub.subset(font)
    name = "PiDoc-" + weight
    for item in font["name"].names:
        rename = {1:"Pi Document Serif",3:name,4:"Pi Document Serif "+weight,6:name,16:"Pi Document Serif"}
        if item.nameID in rename:
            item.string = rename[item.nameID].encode(item.getEncoding())
    cff = font["CFF "].cff
    cff.fontNames[0] = name
    cff.topDictIndex[0].FullName = "Pi Document Serif " + weight
    cff.topDictIndex[0].FamilyName = "Pi Document Serif"
    font.save(dst / (name + ".otf"))
