import json,sys
sp=sys.argv[1]
def op(o,**k): return {"op":o,**k}
def shot(name,*steps,settle=600): return {"name":name,"steps":list(steps),"settle":settle}
def cam(eye,target): return op("camera",eye=eye,target=target)
R=op("reset")
h5a,h5b=[-819,86,563],[-811,92,573]
view=([-800.5,99.5,550.5],[-815,88,568])
shots=[
 shot("rotate-selection-before",R,cam(*view),op("cursor"),op("selectBox",a=h5a,b=h5b),op("logStatus")),
 shot("rotate-selection-preview",op("rotateSelection",quarters=1),op("logPreview"),op("logStatus")),
 shot("rotate-selection-finished",op("finishTransform"),op("logPreview"),op("command",name="apply"),op("logStatus")),
 shot("rotate-selection-undo",op("undo"),op("logStatus")),
 shot("paste-ghost-on-ground",R,cam(*view),op("cursor"),op("selectBox",a=h5a,b=h5b),op("copy",intent="copy"),op("paste"),op("hover",toward=[-790.5,86,560.5]),op("logPreview"),op("logStatus")),
 shot("paste-ghost-cursor-in-sky",op("camera",pitch=-30),op("hover",at=[0.5,0.2]),op("logPreview"),op("logStatus")),
 shot("paste-ghost-over-water",cam([-818.5,88.5,584.5],[-828.5,81.5,590.5]),op("hover",toward=[-828.5,81.9,590.5]),op("logPreview"),op("logStatus")),
 shot("paste-escape",op("escape1"),op("logStatus")),
 shot("paste-escape-twice",op("escape1"),op("logStatus")),
 shot("erase-preview-house7",R,cam([-800.5,92.5,512.5],[-812.5,81,526]),op("cursor"),op("selectBox",a=[-816,78,523],b=[-809,84,529]),op("erasePreview"),op("logPreview"),op("logStatus")),
 shot("erase-preview-cancel",op("cancel"),op("logStatus")),
 shot("delete-same-selection",op("command",name="delete"),op("logPreview"),op("logStatus")),
 shot("delete-undo",op("undo"),op("logStatus")),
 shot("diagnostics-after-empty-region",R,cam([-256.5,140.5,-2280.5],[-256.5,90,-2330.5]),op("cursor"),op("tools",section="World diagnostics"),op("logStatus"),op("issues")),
]
for i,s in enumerate(shots,1): s["name"]="%02d-%s"%(i,s["name"])
cfg={"world":sp+"/world-a-copy-3","output":sp+"/runs/r3/shots","size":[1480,800],"scale":2,"persistentHost":False,"shots":shots}
open(sp+"/tours/r3.json","w").write(json.dumps(cfg,indent=1))
print(len(shots))
