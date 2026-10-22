import sys,os,re,collections
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from world import World
src=World(sys.argv[1]); dst=World(sys.argv[2])
a=tuple(map(int,sys.argv[3].split(','))); b=tuple(map(int,sys.argv[4].split(','))); lo=tuple(map(int,sys.argv[5].split(',')))
DX,DY,DZ=b[0]-a[0]+1,b[1]-a[1]+1,b[2]-a[2]+1
CW={'north':'east','east':'south','south':'west','west':'north'}
def rot_state(s,q):
    name,_,props=s.partition('[')
    if not props: return s
    kv=dict(p.split('=') for p in props.rstrip(']').split(','))
    for _ in range(q):
        if 'facing' in kv and kv['facing'] in CW: kv['facing']=CW[kv['facing']]
        if 'axis' in kv and kv['axis'] in ('x','z'): kv['axis']={'x':'z','z':'x'}[kv['axis']]
        sides={d:kv.get(d) for d in CW if d in kv}
        if len(sides)==4:
            for d in CW: kv[CW[d]]=sides[d]
    return name+'['+','.join('%s=%s'%(k,kv[k]) for k in sorted(kv))+']'
def place(x,z,q):
    for _ in range(q): x,z=(DZ-1)-z,x; DXq=None
    return x,z
best=None
for q in range(4):
    dims=(DX,DZ) if q%2==0 else (DZ,DX)
    ok=0; bad=[]
    for y in range(DY):
        for x in range(DX):
            for z in range(DZ):
                s=src.get(a[0]+x,a[1]+y,a[2]+z)
                # rotate position clockwise q times within box
                px,pz=x,z; w,d=DX,DZ
                for _ in range(q): px,pz=(d-1)-pz,px; w,d=d,w
                t=dst.get(lo[0]+px,lo[1]+y,lo[2]+pz)
                e=rot_state(s,q)
                if t==e: ok+=1
                else: bad.append(((a[0]+x,a[1]+y,a[2]+z),(lo[0]+px,lo[1]+y,lo[2]+pz),e,t))
    print('quarters',q,'match',ok,'of',DX*DY*DZ)
    if best is None or ok>best[0]: best=(ok,q,bad)
ok,q,bad=best
print('best q',q,'mismatches',len(bad))
kinds=collections.Counter((e.split('[')[0],t.split('[')[0] if t else None) for _,_,e,t in bad)
print(kinds.most_common(20))
for row in bad[:40]: print(row)
