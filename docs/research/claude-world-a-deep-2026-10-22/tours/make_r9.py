import json,sys
sp=sys.argv[1]
def op(o,**k): return {"op":o,**k}
def shot(name,*steps,settle=600): return {"name":name,"steps":list(steps),"settle":settle}
R=op("reset")
h5a,h5b=[-819,86,563],[-811,92,573]
def rep(a,b): return [op("replace",**{"from":a,"to":b,"match":"Material"}),op("command",name="apply")]
shots=[
 shot("a1-border-region",R,op("camera",eye=[-256.5,140.5,-2280.5],target=[-256.5,90,-2330.5]),op("cursor"),op("logStatus"),op("issues")),
 shot("a2-border-map",op("map",projection="Top"),op("logStatus")),
 shot("a3-paint-border",R,op("camera",eye=[-256.5,140.5,-2280.5],target=[-256.5,90,-2330.5]),op("cursor"),op("tool",name="Paint"),op("material",name="minecraft:gold_block"),op("brush",radius=0,place=True),op("immediate",value=True),op("click",at=[0.5,0.5]),op("tool",name="Select"),op("logStatus")),
 shot("a3-save-border",op("saveCopy"),op("logStatus"),op("issues")),
 shot("a4-wolves-border",R,op("camera",eye=[-276.4,104.7,-2041.4],target=[-279,103.6,-2044]),op("cursor"),op("logEntitiesFull",near=[-279,103,-2044],radius=6),op("logStatus")),
 shot("a5-village-border",R,op("camera",eye=[12.5,118.5,-2030.5],target=[-5,104,-2052]),op("cursor"),op("logStatus")),
 shot("b1-hidden-creatures",R,op("camera",eye=[-811.5,84.5,548.5],target=[-816.5,81.5,558.5]),op("cursor"),op("view",set={"showsCreatures":False}),op("hover",toward=[-816.4,82.0,559.3]),op("pick",toward=[-816.4,82.0,559.3]),op("logStatus")),
 shot("b1-restore",op("view",set={"showsCreatures":True}),op("reset")),
 shot("f1-delete-preview-mode",R,op("immediate",value=False),op("camera",eye=[-800.5,92.5,512.5],target=[-812.5,81,526]),op("cursor"),op("selectBox",a=[-816,78,523],b=[-809,84,529]),op("command",name="delete"),op("logPreview"),op("logStatus")),
 shot("f1-undo",op("cancel"),op("undo"),op("logStatus")),
 shot("h1-replace-preview",R,op("camera",eye=[-804.5,90.5,556.5],target=[-814,88,567]),op("cursor"),op("selectBox",a=h5a,b=h5b),op("tools",section="Blocks"),op("replace",**{"from":"minecraft:oak_planks","to":"minecraft:spruce_planks","match":"Material"}),op("logPreview"),op("logStatus")),
 shot("h1-applied",op("command",name="apply"),op("logStatus")),
 shot("g1-history",*rep("minecraft:oak_stairs","minecraft:spruce_stairs"),*rep("minecraft:oak_log","minecraft:spruce_log"),*rep("minecraft:oak_slab","minecraft:spruce_slab"),*rep("minecraft:oak_door","minecraft:spruce_door"),*rep("minecraft:oak_fence","minecraft:spruce_fence"),op("tools",section="History"),op("logStatus")),
 shot("j2-move-handle",R,op("immediate",value=True),op("camera",eye=[-800.5,95.5,510.5],target=[-805,82,526]),op("cursor"),op("selectBox",a=[-816,78,523],b=[-809,84,529]),op("copy",intent="move"),op("hover",toward=[-793.5,86,526.5]),op("click",toward=[-793.5,86,526.5]),op("logStatus")),
 shot("j1-diagnostics",R,op("tools",section="World diagnostics")),
 shot("c1-goto-nearby",R,op("camera",eye=[-860.5,90.5,560.5],target=[-871,71,575]),op("cursor"),op("search",kind="All objects",text="bee_nest",scope="Nearby",choose=0),op("searchLog"),op("searchGo"),op("cameraBlock")),
 shot("e1-world-search-after-fix",R,op("search",kind="All objects",text="bee_nest",scope="Whole world"),op("searchLog"),op("issues")),
]
for i,s in enumerate(shots,1): s["name"]="%02d-%s"%(i,s["name"])
cfg={"world":sp+"/world-a-copy-9","output":sp+"/runs/r9/shots","size":[1480,800],"scale":2,"persistentHost":False,"shots":shots}
open(sp+"/tours/r9.json","w").write(json.dumps(cfg,indent=1)); print(len(shots))
