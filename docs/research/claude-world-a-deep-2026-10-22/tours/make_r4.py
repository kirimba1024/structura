import json,sys
sp=sys.argv[1]
def op(o,**k): return {"op":o,**k}
def shot(name,*steps,settle=500): return {"name":name,"steps":list(steps),"settle":settle}
def look(p,d=2.6,h=1.7,ty=0.6,label=None):
    eye=[p[0]+d,p[1]+h,p[2]+d]; t=[p[0],p[1]+ty,p[2]]
    return [op("reset"),op("camera",eye=eye,target=t),op("cursor"),op("hover",toward=t),op("logEntitiesFull",near=p,radius=6)]
M=[
 ("wolf-pale",[-290,71,2910],3.5),("wolf-woods",[-279,103,-2044],3.0),("wolf-rusty",[-260,114,-1674],3.0),("wolf-chestnut",[-2050,66,-47],3.0),
 ("wolf-black",[-2052,69,2058],3.0),("wolf-snowy",[-307,152,924],3.0),("wolf-spotted",[410,137,951],3.0),("wolf-striped",[3052,108,2428],3.0),("wolf-ashen",[2472,64,-1068],3.0),
 ("cats-black-calico-ragdoll",[-818.4,82,556.5],3.5),("cats-red-siamese",[-4.3,104,-2046],3.0),("cats-british-tabby",[-1242.6,65,-973],3.0),
 ("cat-jellie",[-386,91,3277],3.0),("cat-persian",[-1517.2,65,-1323.7],3.0),("cat-white",[-2590,65,734.7],3.0),("cat-all-black-witch",[2389.5,212,-2029.5],3.0),
 ("frog-temperate",[1884,67,-2040],2.4),("frog-cold",[2456,65,-1418],2.4),("axolotls-four",[-175.5,40.5,90],3.2),("parrots",[-374.5,169.5,-1315.5],3.0),
 ("rabbit-white",[-446,152,-244],2.4),("rabbit-splotched",[-690,155,-927.6],2.4),("rabbit-gold",[3446,71,1574],2.4),("rabbit-salt",[-133,128,1044],2.4),("rabbit-black",[-431,103,43],2.4),
 ("fox-red",[-1860,68,-383],2.8),("fox-snow",[-249,104,2031],2.8),
 ("llama-creamy",[1781,88,2456],3.4),("llama-brown",[2533,135,2125],3.4),("llama-gray",[-966,136,-1989],3.4),
 ("horses-a",[-107,109,-318],4.0),("horses-b",[-551,72,-833],4.0),("mooshroom",[764,64,2941],3.4),
 ("panda-brown",[-294,147,-963],3.6),("panda-worried",[-411,97,-1349],3.6),("panda-aggressive",[65,119,-1406],3.6),
 ("villager-savanna",[-2887,100,-1090.5],3.0),("villager-taiga",[-1884,67,1448],3.0),("villager-nitwit",[-1522.3,68,-1306.4],3.0),
 ("goat-no-horns",[-420,165,1040.9],3.0),("goat-screaming",[-363,176,1995],3.0),("drowned-trident",[-173.5,49,2973.5],3.0),
 ("sheep-colors",[-125,92,-480],4.5),("sheep-brown",[-94.3,112,-140.5],3.0),("sheep-pink",[-978,116,-1635],3.0),
 ("bee-nectar",[-276.4,110.9,-16],2.0),("donkeys",[-201,103,-390],3.5),
]
shots=[shot(n,*look(p,d=d)) for n,p,d in M]
shots.append(shot("issues-after-mobs",op("issues"),op("logStatus")))
for i,s in enumerate(shots,1): s["name"]="%02d-%s"%(i,s["name"])
cfg={"world":sp+"/world-a-copy-4","output":sp+"/runs/r4/shots","size":[1480,800],"scale":2,"persistentHost":False,"shots":shots}
open(sp+"/tours/r4.json","w").write(json.dumps(cfg,indent=1))
print(len(shots))
