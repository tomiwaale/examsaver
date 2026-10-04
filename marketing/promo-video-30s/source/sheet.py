# python3 sheet.py out.png cols width img1 img2 …  — labelled contact sheet
import sys, os
from PIL import Image, ImageDraw, ImageFont
out, cols, w, files = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4:]
ims = [Image.open(f).convert('RGB') for f in files]
h = round(ims[0].height * w / ims[0].width)
rows = (len(ims) + cols - 1) // cols
sheet = Image.new('RGB', (cols * (w + 6) + 6, rows * (h + 6) + 6), (40, 40, 40))
font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf', 20)
for i, (f, im) in enumerate(zip(files, ims)):
    x, y = 6 + (i % cols) * (w + 6), 6 + (i // cols) * (h + 6)
    sheet.paste(im.resize((w, h), Image.LANCZOS), (x, y))
    d = ImageDraw.Draw(sheet); lbl = os.path.splitext(os.path.basename(f))[0]
    d.rectangle([x, y, x + 12 * len(lbl) + 10, y + 28], fill=(0, 0, 0)); d.text((x + 5, y + 3), lbl, font=font, fill=(255, 255, 255))
sheet.save(out); print(out, sheet.size)
