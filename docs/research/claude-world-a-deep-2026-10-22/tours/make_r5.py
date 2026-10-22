import json,sys
sp=sys.argv[1]
def op(o,**k): return {"op":o,**k}
def shot(name,*steps,settle=500): return {"name":name,"steps":list(steps),"settle":settle}
R=op("reset")
eye,tgt=[-2876.5,104.5,-1080.5],[-2883,98.5,-1090]
spots=[("minecraft:cat",[-2883.5,98.95,-1093.5]),("minecraft:wolf",[-2880.5,98.95,-1093.5]),("minecraft:skeleton",[-2883.5,98.95,-1087.5]),
       ("minecraft:pillager",[-2880.5,98.95,-1087.5]),("minecraft:villager",[-2883.5,99.0,-1084.5]),("minecraft:sheep",[-2880.5,99.0,-1084.5])]
steps=[R,op("camera",eye=eye,target=tgt),op("cursor"),op("palette",tab="Entities")]
for i,p in spots:
    steps+= [op("chooseResource",kind="Entities",id=i),op("hover",toward=p),op("click",toward=p),op("command",name="apply")]
steps+= [op("cancel"),op("logEntitiesFull",near=[-2882,99,-1089],radius=7)]
shots=[shot("palette-mobs-placed",*steps,settle=800),
       shot("palette-skeleton-close",R,op("camera",eye=[-2881.5,100.6,-1085.0],target=[-2883.5,99.6,-1087.5]),op("cursor"),op("selectEntityAt",block=[-2884,98,-1088]),op("data",entities=True,tab="Properties")),
       shot("palette-villager-vs-native",R,op("camera",eye=[-2884.0,101.0,-1080.5],target=[-2885.5,99.6,-1088.0]),op("cursor"),op("logEntitiesFull",near=[-2887,100,-1090.5],radius=8)),
       shot("palette-mobs-saved",op("saveCopy"),op("logStatus"))]
B=[("pot-sherds",[-880,-11,583]),("vault",[-885,-10,538]),("vault-ominous",[-873,-11,531]),("trial-spawner",[-880,-18,543]),("spawner-zombie",[-777,-16,541]),
   ("skull-ancient",[-262,-46,849]),("lectern-furnace",[-289,-49,922]),("shrieker",[-643,-54,606]),("campfire",[-242,-50,906]),("banner-savanna",[-2893,102,-1094]),("beehive-bees",[-871,71,575])]
for n,p in B:
    c=[p[0]+0.5,p[1]+0.5,p[2]+0.5]
    shots.append(shot("be-"+n,R,op("camera",eye=[c[0]+2.2,c[1]+1.3,c[2]+2.2],target=c),op("cursor"),op("selectBlock",block=p),op("data",tab="Fields"),op("logStatus")))
shots.append(shot("issues-after-be",op("issues")))
for i,s in enumerate(shots,1): s["name"]="%02d-%s"%(i,s["name"])
cfg={"world":sp+"/world-a-copy-5","output":sp+"/runs/r5/shots","size":[1480,800],"scale":2,"persistentHost":False,"shots":shots}
open(sp+"/tours/r5.json","w").write(json.dumps(cfg,indent=1))
print(len(shots))
