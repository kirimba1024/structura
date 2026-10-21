import sys
from PIL import Image, ImageDraw, ImageFont
out=sys.argv[1]; box=tuple(int(v) for v in sys.argv[2].split(',')); files=sys.argv[3:]
ims=[Image.open(f).convert('RGB').crop(box) for f in files]
w=sum(i.width for i in ims)+10*(len(ims)-1); h=max(i.height for i in ims)+40
canvas=Image.new('RGB',(w,h),(20,24,28)); d=ImageDraw.Draw(canvas)
font=ImageFont.truetype('/System/Library/Fonts/Menlo.ttc',22)
x=0
for f,i in zip(files,ims):
    canvas.paste(i,(x,40)); d.text((x+6,8),f.split('/')[-1].rsplit('.',1)[0],font=font,fill=(235,240,245)); x+=i.width+10
canvas.save(out,quality=88)
