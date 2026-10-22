import json,sys
sp=sys.argv[1]
def op(o,**k): return {"op":o,**k}
def shot(name,*steps,settle=600,nowait=False):
    s={"name":name,"steps":list(steps),"settle":settle}
    if nowait: s["nowait"]=True
    return s
R=op("reset")
field=([-842.5,76.5,531.5],[-848,71,539])
r6=[shot("open-while-minecraft-holds-world",R,op("camera",eye=field[0],target=field[1]),op("cursor"),op("logStatus"),op("issues")),
    shot("paint-while-locked",op("tool",name="Paint"),op("material",name="minecraft:gold_block"),op("brush",radius=0,place=True),op("immediate",value=True),op("click",toward=[-848.5,71.0,539.5]),op("tool",name="Select"),op("logStatus")),
    shot("save-while-locked",op("command",name="save"),op("sleep",ms=2500),op("logStatus"),op("issues"),op("expectStatus"))]
big_a,big_b=[-880,-10,520],[-785,37,615]
r7=[shot("big-select",R,op("camera",eye=[-760.5,60.5,500.5],target=[-832,10,567]),op("cursor"),op("selectBox",a=big_a,b=big_b),op("logStatus")),
    shot("big-replace-300ms",op("tools",section="Blocks"),op("replace",**{"from":"minecraft:stone","to":"minecraft:glass","match":"Exact state","nowait":True,"sleep":300}),op("logBusy",nowait=True,sleep=10),settle=300,nowait=True),
    shot("big-replace-2s",op("logBusy",nowait=True,sleep=10),settle=2000,nowait=True),
    shot("big-replace-ready",op("logBusy"),op("logPreview"),op("logStatus")),
    shot("big-apply-300ms",op("command",name="apply",nowait=True,sleep=300),op("logBusy",nowait=True,sleep=10),settle=300,nowait=True),
    shot("big-apply-done",op("logBusy"),op("logStatus")),
    shot("big-view-underground",op("camera",eye=[-832.5,20.5,567.5],target=[-840,5,575]),op("logStatus")),
    shot("big-undo-300ms",op("undo",nowait=True,sleep=300),op("logBusy",nowait=True,sleep=10),settle=300,nowait=True),
    shot("big-undo-done",op("logBusy"),op("logStatus")),
    shot("void-paste-preview",R,op("camera",eye=[-800.5,99.5,550.5],target=[-815,88,568]),op("cursor"),op("selectBox",a=[-819,86,563],b=[-811,92,573]),op("copy",intent="copy"),op("paste"),op("placeTo",x=5000.0,y=80.0,z=0.0),op("logPreview"),op("logStatus")),
    shot("void-paste-applied",op("command",name="apply"),op("logStatus"),op("camera",eye=[5016.5,92.5,-10.5],target=[5004,83,5]),op("logStatus")),
    shot("void-paste-save",op("command",name="save"),op("sleep",ms=2500),op("logStatus"),op("issues")),
    shot("build-limit-top",R,op("camera",eye=field[0],target=field[1]),op("cursor"),op("selectBox",a=[-851,316,537],b=[-849,322,539]),op("logStatus"),op("fill",material="minecraft:stone"),op("logPreview"),op("logStatus")),
    shot("build-limit-bottom",op("cancel"),op("selectBox",a=[-851,-66,537],b=[-849,-62,539]),op("logStatus"),op("fill",material="minecraft:stone"),op("logPreview"),op("logStatus")),
    shot("external-edit",op("cancel"),R,op("camera",eye=field[0],target=field[1]),op("cursor"),op("tool",name="Paint"),op("material",name="minecraft:gold_block"),op("brush",radius=0,place=True),op("immediate",value=True),op("click",toward=[-846.5,71.0,539.5]),op("tool",name="Select"),op("logStatus")),
    shot("external-modify-then-save",op("externalModify",block=[-846,71,539]),op("command",name="save"),op("sleep",ms=2500),op("logStatus"),op("issues"),op("expectStatus")),
    shot("after-refusal-history",op("tools",section="History"),op("logStatus"))]
for name,shots,copy in (("r6",r6,"world-a-copy-7"),("r7",r7,"world-a-copy-6")):
    for i,s in enumerate(shots,1): s["name"]="%02d-%s"%(i,s["name"])
    cfg={"world":sp+"/"+copy,"output":sp+"/runs/"+name+"/shots","size":[1480,800],"scale":2,"persistentHost":False,"shots":shots}
    open(sp+"/tours/"+name+".json","w").write(json.dumps(cfg,indent=1))
    print(name,len(shots))
