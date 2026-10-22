import sys,os,glob
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import nbt
root=sys.argv[1]
for p in [p for p in sorted(glob.glob(root+"/entities/r.*.mca")) if os.path.getsize(p)>=8192]:
    for k,chunk in nbt.region_chunks(p).items():
        for e in chunk.get('Entities',[]):
            if len(e)<=8 or 'Health' not in e and e.get('id') not in ('minecraft:item','minecraft:chest_minecart','minecraft:falling_block','minecraft:painting','minecraft:item_frame'):
                if e.get('id') in ('minecraft:chest_minecart','minecraft:item'): continue
                print(os.path.basename(p),e.get('id'),[round(v,1) for v in e.get('Pos',[])],sorted(e.keys())[:14])
