import json,sys
sp=sys.argv[1]
def op(o,**k): return {"op":o,**k}
def shot(name,*steps,settle=600): return {"name":name,"steps":list(steps),"settle":settle}
def cam(eye,target): return op("camera",eye=eye,target=target)
R=op("reset")
odd_eye,odd_t=[-100.5,98.5,-66.5],[-106.5,95.6,-71.5]
vil_eye,vil_t=[-811.5,84.5,548.5],[-816.5,81.5,558.5]
fl_eye,fl_t=[-806.5,90.5,556.5],[-815,88,568]
shots=[
 shot("odd-entities",R,cam(odd_eye,odd_t),op("cursor"),op("hover",toward=[-105.2,96.0,-71.7]),op("issues")),
 shot("unknown-entity-inspector",op("selectEntityAt",block=[-106,95,-72]),op("data",entities=True,tab="Properties"),op("logStatus")),
 shot("lightning-inspector",R,cam(odd_eye,odd_t),op("cursor"),op("selectEntityAt",block=[-108,95,-71]),op("data",entities=True,tab="Properties"),op("logStatus")),
 shot("bee-nest-data",R,cam([-153.5,98.5,-121.5],[-157.5,96.5,-125.5]),op("cursor"),op("selectBlock",block=[-158,96,-126]),op("data",tab="NBT"),op("logStatus")),
 shot("jockey-underwater",R,cam([-1081.5,55,2389.5],[-1086.5,49.5,2394.5]),op("cursor"),op("hover",toward=[-1086.5,49.6,2394.5]),op("logEntitiesFull",near=[-1086.5,49,2394.5],radius=3)),
 shot("jockey-selected",op("selectEntityAt",block=[-1087,49,2394]),op("data",entities=True,tab="Properties"),op("logStatus")),
 shot("minecart-inventory",R,cam([-13.5,-16.2,-462.5],[-17.5,-17.4,-466.5]),op("cursor"),op("selectEntityAt",block=[-18,-18,-467]),op("data",entities=True,tab="Inventory"),op("logStatus")),
 shot("creatures-hidden-hover",R,cam(vil_eye,vil_t),op("cursor"),op("view",set={"showsCreatures":False}),op("hover",toward=[-816.4,82.0,559.3])),
 shot("creatures-hidden-pick",op("pick",toward=[-816.4,82.0,559.3]),op("logStatus")),
 shot("creatures-shown-again",op("view",set={"showsCreatures":True})),
 shot("clip-cut-hover",R,cam(fl_eye,fl_t),op("cursor"),op("sliceMap",projection="North",plane=568),op("clip",mode="Cut"),op("map"),op("hover",toward=[-815,88.5,563.5]),op("logStatus")),
 shot("clip-cut-pick",op("pick",toward=[-815,88.5,563.5]),op("logStatus")),
 shot("clip-layer-hover",op("clip",mode="Layer"),op("hover",toward=[-815,88.5,563.5])),
 shot("clip-cut-paint-click",op("clip",mode="Cut"),op("tool",name="Paint"),op("material",name="minecraft:gold_block"),op("brush",radius=0,place=True),op("immediate",value=True),op("hover",toward=[-815,88.5,563.5]),op("click",toward=[-815,88.5,563.5]),op("expectBlocks",blocks=[[-815,88,563],[-815,88,562],[-815,88,567],[-815,88,568],[-815,88,569]]),op("logStatus")),
 shot("clip-paint-undo",op("undo"),op("clip",mode="All"),op("tool",name="Select")),
 shot("search-bee-nest",R,op("search",kind="All objects",text="bee_nest",scope="Whole world",choose=0),op("searchLog")),
 shot("search-go-bee-nest",op("searchGo"),op("cameraBlock")),
 shot("search-minecart-go",R,op("search",kind="All objects",text="chest_minecart",scope="Whole world",choose=0),op("searchLog"),op("searchGo"),op("cameraBlock")),
 shot("search-select-minecart",op("search",kind="All objects",text="chest_minecart",scope="Whole world",choose=0),op("searchSelect"),op("logStatus")),
 shot("search-signs",R,op("search",kind="All objects",text="sign",scope="Whole world"),op("searchLog")),
 shot("map-click-select",R,cam(vil_eye,vil_t),op("cursor"),op("map",projection="Top"),op("mapClick",block=[-812,84,526]),op("logStatus")),
 shot("map-double-click",op("mapClick",block=[-812,84,526],teleport=True),op("cameraBlock")),
 shot("move-house7-ghost",R,cam([-800.5,95.5,510.5],[-805,82,526]),op("cursor"),op("selectBox",a=[-816,78,523],b=[-809,84,529]),op("logEntitiesFull",near=[-812.5,80,526],radius=6),op("copy",intent="move"),op("hover",toward=[-793.5,86,526.5]),op("logPreview")),
 shot("move-house7-placed",op("click",toward=[-793.5,86,526.5]),op("logPreview"),op("command",name="apply"),op("logStatus"),op("expectBlockEntity",block=[-811,79,525]),op("expectBlockEntity",block=[-814,79,526]),op("logEntitiesFull",near=[-800,82,526],radius=20)),
 shot("move-house7-undo",op("undo"),op("logStatus"),op("expectBlockEntity",block=[-811,79,525]),op("logEntitiesFull",near=[-800,82,526],radius=20)),
 shot("move-house7-redo",op("redo"),op("logStatus")),
 shot("duplicate-cat",R,cam([-812.5,85,550.5],[-818,82,556.5]),op("cursor"),op("selectEntityAt",block=[-818,82,556]),op("copy",intent="duplicate"),op("hover",toward=[-822.5,82,552.5]),op("click",toward=[-822.5,82,552.5]),op("command",name="apply"),op("logEntitiesFull",near=[-819,82,555],radius=8),op("logStatus")),
 shot("effect-lightning",R,cam([-845.5,75.5,531.5],[-845.5,71,539.5]),op("cursor"),op("palette",tab="Effects"),op("chooseResource",kind="Entities",id="minecraft:lightning_bolt"),op("hover",toward=[-845.5,71.0,539.5]),op("click",toward=[-845.5,71.0,539.5]),op("command",name="apply"),op("logEntitiesFull",near=[-845.5,71,539.5],radius=2),op("logStatus")),
 shot("effect-firework",op("chooseResource",kind="Entities",id="minecraft:firework_rocket"),op("hover",toward=[-842.5,71.0,539.5]),op("click",toward=[-842.5,71.0,539.5]),op("command",name="apply"),op("logEntitiesFull",near=[-842.5,71,539.5],radius=2),op("cancel")),
 shot("save-copy",R,op("saveCopy"),op("logStatus"),op("issues")),
 shot("big-window",op("size",value=[2560,1440]),R,cam(vil_eye,vil_t),op("cursor"),op("selectBox",a=[-819,86,563],b=[-811,92,573])),
 shot("big-window-map",op("map",projection="Top")),
]
for i,s in enumerate(shots,1): s["name"]="%02d-%s"%(i,s["name"])
cfg={"world":sp+"/world-a-copy-1","output":sp+"/runs/r1/shots","size":[1480,800],"scale":2,"persistentHost":False,"shots":shots}
open(sp+"/tours/r1.json","w").write(json.dumps(cfg,indent=1))
print(len(shots))
