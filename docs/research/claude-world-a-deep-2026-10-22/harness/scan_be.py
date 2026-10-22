import sys,os,collections,json
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import nbt
root=sys.argv[1]
out=collections.defaultdict(list)
for r in sys.argv[2:]:
    p=root+'/region/'+r
    for k,ch in nbt.region_chunks(p).items():
        for be in ch.get('block_entities',[]):
            i=be['id'].split(':')[1]
            if len(out[i])<4:
                extra={kk:(str(v)[:120]) for kk,v in be.items() if kk not in('x','y','z','id','keepPacked')}
                out[i].append(((be['x'],be['y'],be['z']),extra))
            else: out[i].append(None)
for i,v in sorted(out.items(),key=lambda t:-len(t[1])):
    print(i,len(v),[x for x in v if x][:3])
