import json,sys
sp=sys.argv[1]
def op(o,**k): return {"op":o,**k}
def shot(name,*steps,settle=600): return {"name":name,"steps":list(steps),"settle":settle}
def cam(eye,target): return op("camera",eye=eye,target=target)
R=op("reset")
ne_eye,ne_t=[-804.5,90.5,556.5],[-814,88,567]
sw_eye,sw_t=[-826.5,97.5,581.5],[-815,89,568]
h5a,h5b=[-819,86,563],[-811,92,573]
def rep(a,b): return [op("replace",**{"from":a,"to":b,"match":"Material"}),op("logPreview"),op("command",name="apply"),op("logStatus")]
shots=[
 shot("pick-first-corner",R,cam(ne_eye,ne_t),op("cursor"),op("pick",toward=[-810.6,86.5,562.95]),op("logStatus")),
 shot("shift-pick-from-other-side",cam(sw_eye,sw_t),op("pick",toward=[-818.5,92.95,572.5],extend=True),op("logStatus")),
 shot("selection-as-built-box",op("selectBox",a=h5a,b=h5b),cam(ne_eye,ne_t),op("logStatus")),
 shot("replace-planks-preview",op("tools",section="Blocks"),op("replace",**{"from":"minecraft:oak_planks","to":"minecraft:spruce_planks","match":"Material"}),op("logPreview"),op("logStatus")),
 shot("replace-planks-applied",op("command",name="apply"),op("logStatus")),
 shot("reskin-rest",*rep("minecraft:oak_stairs","minecraft:spruce_stairs"),*rep("minecraft:oak_log","minecraft:spruce_log"),*rep("minecraft:oak_slab","minecraft:spruce_slab"),*rep("minecraft:oak_door","minecraft:spruce_door"),*rep("minecraft:oak_fence","minecraft:spruce_fence"),op("expectBlocks",blocks=[[-815,87,563],[-815,88,563],[-811,87,568],[-819,87,568]])),
 shot("reskin-other-side",cam(sw_eye,sw_t)),
 shot("history-after-reskin",op("tools",section="History"),op("logStatus")),
 shot("rotate-in-place-preview",R,cam([-800.5,99.5,550.5],[-815,88,568]),op("cursor"),op("selectBox",a=h5a,b=h5b),op("turn",quarters=1),op("logPreview"),op("logStatus")),
 shot("rotate-in-place-applied",op("command",name="apply"),op("logStatus"),op("logPreview")),
 shot("rotate-undo",op("undo"),op("logStatus")),
 shot("delete-house7-preview",R,cam([-800.5,92.5,512.5],[-812.5,81,526]),op("cursor"),op("selectBox",a=[-816,78,523],b=[-809,84,529]),op("logEntitiesFull",near=[-812.5,80,526],radius=7),op("command",name="delete"),op("logPreview"),op("logStatus")),
 shot("delete-house7-applied",op("command",name="apply"),op("logStatus"),op("logEntitiesFull",near=[-812.5,80,526],radius=7)),
 shot("delete-house7-undo",op("undo"),op("logStatus"),op("logEntitiesFull",near=[-812.5,80,526],radius=7)),
 shot("fill-platform-preview",R,cam([-842.5,76.5,531.5],[-848,71,539]),op("cursor"),op("selectBox",a=[-851,71,537],b=[-845,71,541]),op("fill",material="minecraft:smooth_stone"),op("logPreview"),op("logStatus")),
 shot("fill-platform-applied",op("command",name="apply"),op("logStatus"),op("expectBlocks",blocks=[[-851,71,537],[-848,71,539],[-845,71,541],[-844,71,539]])),
 shot("jockey-duplicate",R,cam([-1081.5,55,2389.5],[-1086.5,49.5,2394.5]),op("cursor"),op("selectEntityAt",block=[-1087,49,2394]),op("copy",intent="duplicate"),op("hover",toward=[-1083.5,50.2,2391.5]),op("click",toward=[-1083.5,50.2,2391.5]),op("command",name="apply"),op("logEntitiesFull",near=[-1085,50,2393],radius=6),op("logStatus")),
 shot("copy-house-cursor-in-sky",R,cam([-800.5,99.5,550.5],[-815,88,568]),op("cursor"),op("selectBox",a=h5a,b=h5b),op("copy",intent="copy"),op("camera",pitch=-35),op("hover",at=[0.5,0.25]),op("logPreview"),op("logStatus")),
 shot("copy-house-cursor-on-ground",op("camera",pitch=20),op("hover",toward=[-790.5,86,560.5]),op("logPreview")),
 shot("cancel-paste",op("cancel"),op("logStatus")),
 shot("empty-entity-region-view",R,cam([-256.5,140.5,-2280.5],[-256.5,90,-2330.5]),op("cursor"),op("issues"),op("logStatus")),
 shot("empty-entity-region-pick",op("pick",toward=[-256.5,60,-2330.5]),op("logStatus"),op("cameraBlock")),
 shot("empty-entity-region-search-nearby",op("search",kind="All objects",text="",scope="Nearby"),op("searchLog"),op("issues")),
 shot("empty-entity-region-map",op("reset"),op("map",projection="Top"),op("logStatus")),
 shot("empty-entity-region-paint",op("reset"),op("camera",eye=[-256.5,140.5,-2280.5],target=[-256.5,90,-2330.5]),op("cursor"),op("tool",name="Paint"),op("material",name="minecraft:gold_block"),op("brush",radius=0,place=True),op("immediate",value=True),op("click",toward=[-256.5,60,-2330.5]),op("logStatus")),
 shot("empty-entity-region-save",op("tool",name="Select"),op("saveCopy"),op("logStatus"),op("issues")),
 shot("final-history",op("tools",section="History"),op("logStatus"),op("issues")),
]
for i,s in enumerate(shots,1): s["name"]="%02d-%s"%(i,s["name"])
cfg={"world":sp+"/world-a-copy-2","output":sp+"/runs/r2/shots","size":[1480,800],"scale":2,"persistentHost":False,"shots":shots}
open(sp+"/tours/r2.json","w").write(json.dumps(cfg,indent=1))
print(len(shots))
