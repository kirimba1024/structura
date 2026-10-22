import sys,os,glob,json,collections
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import nbt
root=sys.argv[1]
counts=collections.Counter(); picks=collections.defaultdict(list)
for path in [p for p in sorted(glob.glob(root+"/entities/r.*.mca")) if os.path.getsize(p)>=8192]:
    for key,chunk in nbt.region_chunks(path).items():
        for e in chunk.get('Entities',[]):
            i=e.get('id','?'); counts[i]+=1
            pos=[round(v,2) for v in e.get('Pos',[0,0,0])]
            info={'id':i,'pos':pos}
            if 'CustomName' in e: info['name']=e['CustomName']
            if 'leash' in e or 'Leash' in e: info['leash']=e.get('leash',e.get('Leash'))
            if 'Owner' in e: info['owner']=True
            b=e.get('Brain',{}).get('memories',{})
            if b: info['memories']={k:v.get('value') for k,v in b.items() if isinstance(v,dict)}
            if 'Passengers' in e: info['passengers']=[p.get('id') for p in e['Passengers']]
            if i in ('minecraft:item_frame','minecraft:glow_item_frame','minecraft:painting','minecraft:armor_stand','minecraft:leash_knot','minecraft:minecart','minecraft:chest_minecart','minecraft:boat','minecraft:chest_boat') or 'leash' in info or 'name' in info or 'passengers' in info or 'owner' in info:
                info.update({k:e[k] for k in ('facing','Facing','variant','Item','Rotation') if k in e})
                picks[i].append(info)
            elif i=='minecraft:villager' and len(picks[i])<400:
                info['profession']=e.get('VillagerData',{}).get('profession')
                picks[i].append(info)
print(json.dumps({'counts':counts.most_common(),'picks':picks},default=str))
