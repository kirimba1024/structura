import sys,os,glob,json
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import nbt
root=sys.argv[1]; want=set(sys.argv[2].split(',')); limit=int(sys.argv[3]) if len(sys.argv)>3 else 5
found={}
for path in [p for p in sorted(glob.glob(root+"/entities/r.*.mca")) if os.path.getsize(p)>=8192]:
    for key,chunk in nbt.region_chunks(path).items():
        for e in chunk.get('Entities',[]):
            i=e.get('id')
            if i in want and len(found.setdefault(i,[]))<limit:
                d={k:v for k,v in e.items() if k not in ('Brain','Attributes','Offers','Gossips')}
                found[i].append(json.dumps(d,default=lambda b: '<bytes>')[:700])
for k,v in found.items():
    print('==',k)
    for x in v: print('  ',x)
