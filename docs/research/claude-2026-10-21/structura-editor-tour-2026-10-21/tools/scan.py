import sys,os,json,collections
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import nbt
from multiprocessing import Pool
W='<LOCAL>/Library/Application Support/minecraft/saves/A/'
KEEP={'minecraft:bell','minecraft:sign','minecraft:hanging_sign','minecraft:banner','minecraft:lectern','minecraft:brewing_stand','minecraft:enchanting_table','minecraft:bed','minecraft:barrel','minecraft:furnace','minecraft:smoker','minecraft:blast_furnace','minecraft:campfire','minecraft:jukebox','minecraft:skull','minecraft:end_portal','minecraft:conduit','minecraft:beacon','minecraft:chiseled_bookshelf','minecraft:crafter','minecraft:shulker_box','minecraft:command_block','minecraft:structure_block','minecraft:hopper','minecraft:dropper','minecraft:comparator','minecraft:daylight_detector','minecraft:piston','minecraft:suspicious_sand','minecraft:brushable_block'}
def scan(name):
    out={'be':[], 'ent':[], 'becount':collections.Counter(), 'entcount':collections.Counter()}
    try:
        for k,c in nbt.region_chunks(W+'region/'+name).items():
            for b in c.get('block_entities',[]):
                out['becount'][b['id']]+=1
                if b['id'] in KEEP: out['be'].append((b['id'],b['x'],b['y'],b['z']))
    except Exception as e: out['err']=str(e)
    try:
        for k,c in nbt.region_chunks(W+'entities/'+name).items():
            for e in c.get('Entities',[]):
                out['entcount'][e['id']]+=1
                if e['id'] in ('minecraft:villager','minecraft:iron_golem','minecraft:cat','minecraft:wandering_trader','minecraft:armor_stand','minecraft:item_frame','minecraft:glow_item_frame','minecraft:painting','minecraft:horse','minecraft:llama','minecraft:allay','minecraft:camel','minecraft:sniffer','minecraft:panda','minecraft:fox','minecraft:frog','minecraft:goat','minecraft:mooshroom','minecraft:polar_bear','minecraft:turtle','minecraft:armadillo','minecraft:parrot','minecraft:wolf','minecraft:villager','minecraft:pillager'):
                    x,y,z=e['Pos']; out['ent'].append((e['id'],round(x,1),round(y,1),round(z,1)))
    except Exception as e: pass
    return name,out
if __name__=='__main__':
    names=sorted(os.listdir(W+'region'))
    res={}
    with Pool(8) as p:
        for name,out in p.imap_unordered(scan,names):
            res[name]=out
    be=collections.Counter(); ent=collections.Counter()
    for o in res.values(): be.update(o['becount']); ent.update(o['entcount'])
    json.dump({'be':be.most_common(),'ent':ent.most_common(),'regions':{k:{'be':v['be'],'ent':v['ent']} for k,v in res.items()}},open(sys.argv[1],'w'))
    print('done',len(res))
