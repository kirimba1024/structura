import sys,os,json
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from world import World
copy=World(sys.argv[1]); orig=World(sys.argv[2])
def ents(w,cx0,cz0,r=1):
    out=[]
    for dx in range(-r,r+1):
        for dz in range(-r,r+1):
            out+=w.entities(cx0+dx,cz0+dz)
    return out
def near(es,p,rad):
    return [e for e in es if sum((a-b)**2 for a,b in zip(e['Pos'],p))<=rad*rad]
print('== effects on field (-845,71,539)')
for e in near(ents(copy,-845>>4,539>>4),(-844,71,539.5),4):
    print('  ',e['id'],[round(v,2) for v in e['Pos']],sorted(e.keys()))
print('== cats near bell')
for w,name in ((orig,'orig'),(copy,'copy')):
    for e in near(ents(w,-818>>4,556>>4),(-819,82,555),10):
        if e['id']=='minecraft:cat': print('  ',name,[round(v,2) for v in e['Pos']],e['UUID'],'keys',len(e))
print('== house7 source BE')
for p in [(-811,79,525),(-814,79,526),(-814,79,527)]:
    print('  ',p,'copy',copy.get(*p),'BE',(copy.block_entity(*p) or {}).get('id'),'| orig',orig.get(*p))
print('== villagers near house7 (orig vs copy)')
for w,name in ((orig,'orig'),(copy,'copy')):
    for e in near(ents(w,-812>>4,526>>4,2),(-805,80,526),25):
        if e['id']=='minecraft:villager': print('  ',name,[round(v,2) for v in e['Pos']],e['UUID'])
print('== chests/beds east of house7 in copy')
for cx in range((-812)>>4,(-780>>4)+1):
    for cz in range(518>>4,(535>>4)+1):
        ch=copy.chunk(cx,cz)
        for be in (ch or {}).get('block_entities',[]):
            if be['id'] in('minecraft:chest','minecraft:bed') and -812<=be['x']<=-780: print('  ',be['id'],be['x'],be['y'],be['z'],{k:v for k,v in be.items() if k in('LootTable','Items')})
