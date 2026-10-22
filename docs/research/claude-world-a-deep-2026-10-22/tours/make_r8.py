import json,sys
sp=sys.argv[1]
def op(o,**k): return {"op":o,**k}
def shot(name,*steps,settle=600): return {"name":name,"steps":list(steps),"settle":settle}
R=op("reset"); field=([-842.5,76.5,531.5],[-848,71,539])
touch=sp+"/tools/game_touch_chunk.py"
def paint(p): return [op("tool",name="Paint"),op("material",name="minecraft:gold_block"),op("brush",radius=0,place=True),op("immediate",value=True),op("click",toward=p),op("tool",name="Select"),op("logStatus")]
shots=[shot("edit-chunk-a",R,op("camera",eye=field[0],target=field[1]),op("cursor"),*paint([-846.5,71.0,539.5])),
 shot("game-saved-other-chunk-then-save",op("shell",args=[touch,"$WORLD","-820","560"]),op("command",name="save"),op("sleep",ms=2500),op("logStatus"),op("issues"),op("expectStatus")),
 shot("edit-chunk-a-again",*paint([-844.5,71.0,539.5])),
 shot("game-saved-edited-chunk-then-save",op("shell",args=[touch,"$WORLD","-846","539"]),op("command",name="save"),op("sleep",ms=2500),op("logStatus"),op("issues"),op("expectStatus")),
 shot("second-save-attempt",op("command",name="save"),op("sleep",ms=2500),op("logStatus"),op("expectStatus")),
 shot("history-after-refusal",op("tools",section="History"),op("logStatus"))]
for i,s in enumerate(shots,1): s["name"]="%02d-%s"%(i,s["name"])
cfg={"world":sp+"/world-a-copy-8","output":sp+"/runs/r8/shots","size":[1480,800],"scale":2,"persistentHost":False,"shots":shots}
open(sp+"/tours/r8.json","w").write(json.dumps(cfg,indent=1)); print(len(shots))
