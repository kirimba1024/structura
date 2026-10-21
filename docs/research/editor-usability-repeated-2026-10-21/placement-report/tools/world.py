import sys,os
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import nbt
class World:
    def __init__(self,root):
        self.root=root.rstrip('/')+'/'; self._reg={}; self._sec={}
    def region(self,rx,rz,kind='region'):
        k=(kind,rx,rz)
        if k not in self._reg:
            p=self.root+'%s/r.%d.%d.mca'%(kind,rx,rz)
            self._reg[k]=nbt.region_chunks(p) if os.path.exists(p) else {}
        return self._reg[k]
    def chunk(self,cx,cz,kind='region'):
        return self.region(cx>>5,cz>>5,kind).get((cx&31,cz&31))
    @staticmethod
    def fmt(p):
        return p['Name']+('' if 'Properties' not in p else '['+','.join('%s=%s'%kv for kv in sorted(p['Properties'].items()))+']')
    def section(self,cx,cz,sy):
        k=(cx,cz,sy)
        if k not in self._sec:
            c=self.chunk(cx,cz); out=None
            if c:
                for s in c.get('sections',[]):
                    if s['Y']==sy:
                        bs=s.get('block_states')
                        if bs:
                            pal=[self.fmt(p) for p in bs['palette']]
                            if 'data' not in bs: out=[pal[0]]*4096
                            else:
                                bits=max(4,(len(pal)-1).bit_length()); per=64//bits; mask=(1<<bits)-1; out=[]
                                for l in bs['data']:
                                    v=l&((1<<64)-1)
                                    for i in range(per):
                                        if len(out)<4096: out.append(pal[(v>>(i*bits))&mask])
                        break
            self._sec[k]=out
        return self._sec[k]
    def get(self,x,y,z):
        b=self.section(x>>4,z>>4,y>>4)
        if b is None: return None
        return b[((y&15)*16+(z&15))*16+(x&15)]
    def block_entity(self,x,y,z):
        c=self.chunk(x>>4,z>>4)
        for b in (c or {}).get('block_entities',[]):
            if (b['x'],b['y'],b['z'])==(x,y,z): return b
    def entities(self,cx,cz):
        c=self.chunk(cx,cz,'entities')
        return (c or {}).get('Entities',[])
