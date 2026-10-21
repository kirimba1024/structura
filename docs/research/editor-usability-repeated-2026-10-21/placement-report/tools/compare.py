import sys,os,hashlib,json,collections
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import nbt
from world import World
def sha(p):
    return hashlib.sha256(open(p,'rb').read()).hexdigest() if os.path.exists(p) else None
def states(sec):
    bs=sec.get('block_states')
    if not bs: return None
    pal=[World.fmt(p) for p in bs['palette']]
    if 'data' not in bs: return [pal[0]]*4096
    bits=max(4,(len(pal)-1).bit_length()); per=64//bits; mask=(1<<bits)-1; out=[]
    for l in bs['data']:
        v=l&((1<<64)-1)
        for i in range(per):
            if len(out)<4096: out.append(pal[(v>>(i*bits))&mask])
    return out
def chunk_diff(a,b,cx,cz):
    out=[]
    sa={s['Y']:s for s in a.get('sections',[])}; sb={s['Y']:s for s in b.get('sections',[])}
    for y in sorted(set(sa)|set(sb)):
        A=sa.get(y,{}); B=sb.get(y,{})
        ba=states(A) if A else None; bb=states(B) if B else None
        if ba!=bb:
            n=0
            for i in range(4096):
                x=ba[i] if ba else None; z=bb[i] if bb else None
                if x!=z:
                    n+=1
                    if n<=6: out.append(('block',(cx*16+(i&15),y*16+(i>>8),cz*16+((i>>4)&15)),x,z))
            if n>6: out.append(('block-more',y,n))
        for key in ('SkyLight','BlockLight','biomes'):
            if A.get(key)!=B.get(key): out.append(('section-'+key,y,'present' if key in A else 'absent','present' if key in B else 'absent'))
    bea={(e['x'],e['y'],e['z']):e for e in a.get('block_entities',[])}; beb={(e['x'],e['y'],e['z']):e for e in b.get('block_entities',[])}
    for k in sorted(set(bea)|set(beb)):
        if bea.get(k)!=beb.get(k): out.append(('block_entity',k,bea.get(k) and bea[k].get('id'),beb.get(k) and beb[k].get('id'),sorted(set(bea.get(k,{}))^set(beb.get(k,{})))))
    for key in sorted(set(a)|set(b)):
        if key in ('sections','block_entities'): continue
        if a.get(key)!=b.get(key): out.append(('chunk-'+key, str(a.get(key))[:80], str(b.get(key))[:80]))
    return out
def ent_diff(a,b):
    ea={tuple(e['UUID']):e for e in a.get('Entities',[])}; eb={tuple(e['UUID']):e for e in b.get('Entities',[])}
    out=[]
    for k in set(ea)|set(eb):
        if ea.get(k)!=eb.get(k):
            x=ea.get(k); y=eb.get(k)
            keys=sorted(kk for kk in set(x or {})|set(y or {}) if (x or {}).get(kk)!=(y or {}).get(kk))
            out.append(('entity',(x or y)['id'],[round(v,2) for v in (x or y)['Pos']],'removed' if y is None else 'added' if x is None else 'changed '+','.join(keys)))
    return out
def compare(A,B,label):
    print('=====',label)
    total=collections.Counter()
    for kind in ('region','entities'):
        names=sorted(set(os.listdir(A+'/'+kind))|set(os.listdir(B+'/'+kind)))
        for n in names:
            pa=A+'/'+kind+'/'+n; pb=B+'/'+kind+'/'+n
            if sha(pa)==sha(pb): continue
            ca=nbt.region_chunks(pa) if os.path.exists(pa) else {}; cb=nbt.region_chunks(pb) if os.path.exists(pb) else {}
            rx,rz=map(int,n.split('.')[1:3])
            for k in sorted(set(ca)|set(cb)):
                a=ca.get(k,{}); b=cb.get(k,{})
                if a==b: continue
                cx,cz=rx*32+k[0],rz*32+k[1]
                d=chunk_diff(a,b,cx,cz) if kind=='region' else ent_diff(a,b)
                if d:
                    print(' ',kind,n,'chunk',(cx,cz))
                    for t in d: print('     ',t); total[t[0]]+=1
    print('  totals',dict(total))
if __name__=='__main__':
    for spec in sys.argv[1:]:
        a,b,label=spec.split('|')
        compare(a,b,label)
