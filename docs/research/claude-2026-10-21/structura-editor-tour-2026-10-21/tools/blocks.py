import sys,os,math
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import nbt
W='<LOCAL>/Library/Application Support/minecraft/saves/A/'
_cache={}
def region(rx,rz):
    k=(rx,rz)
    if k not in _cache: _cache[k]=nbt.region_chunks(W+'region/r.%d.%d.mca'%(rx,rz))
    return _cache[k]
def chunk(cx,cz):
    return region(cx>>5,cz>>5).get((cx&31,cz&31))
def section_blocks(sec):
    bs=sec.get('block_states'); 
    if not bs: return None
    pal=[p['Name']+('' if 'Properties' not in p else '['+','.join('%s=%s'%kv for kv in sorted(p['Properties'].items()))+']') for p in bs['palette']]
    if 'data' not in bs: return [pal[0]]*4096
    bits=max(4,(len(pal)-1).bit_length()); per=64//bits; mask=(1<<bits)-1
    out=[]
    for l in bs['data']:
        v=l & ((1<<64)-1)
        for i in range(per):
            if len(out)<4096: out.append(pal[(v>>(i*bits))&mask])
    return out
_sec={}
def get(x,y,z):
    cx,cz,sy=x>>4,z>>4,y>>4
    k=(cx,cz,sy)
    if k not in _sec:
        c=chunk(cx,cz); blocks=None
        if c:
            for s in c.get('sections',[]):
                if s['Y']==sy: blocks=section_blocks(s); break
        _sec[k]=blocks
    b=_sec[k]
    if b is None: return 'minecraft:air'
    return b[((y&15)*16+(z&15))*16+(x&15)]
