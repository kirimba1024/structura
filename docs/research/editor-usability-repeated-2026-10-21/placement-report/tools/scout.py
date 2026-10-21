import sys,os,collections
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from world import World
w=World(sys.argv[1])
x0,x1,z0,z1,y0,y1=map(int,sys.argv[2:8])
want=sys.argv[8].split(',')
found=collections.defaultdict(list)
for x in range(x0,x1+1):
    for z in range(z0,z1+1):
        for y in range(y0,y1+1):
            s=w.get(x,y,z)
            if not s: continue
            for k in want:
                if k in s: found[k].append((x,y,z,s))
for k in want:
    v=found[k]; print('==',k,len(v))
    for t in v[:int(sys.argv[9]) if len(sys.argv)>9 else 12]: print('  ',t)
