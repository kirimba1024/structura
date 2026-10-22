import sys,os,glob,json,collections
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import nbt
root=sys.argv[1]
def key(e):
    i=e['id'].split(':')[1]
    if i in('wolf','cat','frog'): return e.get('variant')
    if i in('axolotl','parrot','llama','horse'): return e.get('Variant')
    if i=='rabbit': return e.get('RabbitType')
    if i in('fox','mooshroom'): return e.get('Type')
    if i=='sheep': return (e.get('Color'),e.get('Sheared'))
    if i=='panda': return (e.get('MainGene'),e.get('HiddenGene'))
    if i in('villager','zombie_villager'): v=e.get('VillagerData',{}); return (v.get('type'),v.get('profession'),v.get('level'))
    if i=='goat': return (e.get('HasLeftHorn'),e.get('HasRightHorn'),e.get('IsScreamingGoat'))
    if i in('donkey','mule'): return e.get('ChestedHorse')
    if i=='drowned': return tuple(h.get('id') for h in e.get('HandItems',[]) if h)
    if i=='bee': return e.get('HasNectar')
    if i=='iron_golem': return round(e.get('Health',100))
    if i in('turtle','polar_bear','zombie','chicken','cow','pig'): return e.get('IsBaby',0) if 'IsBaby' in e else (e.get('Age',0)<0)
    if i=='tropical_fish': return e.get('Variant')
    return None
out=collections.defaultdict(lambda: {'n':0,'pos':[]})
for p in [p for p in sorted(glob.glob(root+"/entities/r.*.mca")) if os.path.getsize(p)>=8192]:
    for k,chunk in nbt.region_chunks(p).items():
        for e in chunk.get('Entities',[]):
            i=e.get('id','?')
            if i in ('minecraft:item','minecraft:chest_minecart'): continue
            kk=(i.split(':')[1],str(key(e)))
            d=out[kk]; d['n']+=1
            if len(d['pos'])<3: d['pos'].append([round(v,1) for v in e['Pos']])
for (i,k),d in sorted(out.items()):
    print(i,k,d['n'],d['pos'])
