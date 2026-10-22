import sys
from PIL import Image, ImageDraw
out=sys.argv[1]; cols=int(sys.argv[2]); cw,ch=int(sys.argv[3]),int(sys.argv[4]); files=sys.argv[5:]
cells=[]
for f in files:
    im=Image.open(f); W,H=im.size
    cx,cy=1480*W//2960, 800*H//1600
    box=(cx-cw//2, cy-ch//2, cx+cw//2, cy+ch//2)
    c=im.crop(box).resize((cw//2,ch//2))
    d=ImageDraw.Draw(c); name=f.split('/')[-1][:-4]
    d.rectangle((0,0,len(name)*7+6,14),fill=(0,0,0)); d.text((3,1),name,fill=(255,255,255))
    cells.append(c)
rows=(len(cells)+cols-1)//cols
g=Image.new('RGB',(cols*cw//2,rows*ch//2),'white')
for i,c in enumerate(cells): g.paste(c,((i%cols)*cw//2,(i//cols)*ch//2))
g.save(out,quality=85)
