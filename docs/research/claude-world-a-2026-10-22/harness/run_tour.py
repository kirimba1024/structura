import json,os,subprocess,sys,time,hashlib
from pathlib import Path
sp=Path(sys.argv[1]); tour=Path(sys.argv[2]).resolve()
cfg=json.loads(tour.read_text())
original=Path.home()/'Library/Application Support/minecraft/saves/A'
def stamp(root): return {str(p.relative_to(root)):(p.stat().st_size,p.stat().st_mtime_ns) for p in sorted(root.rglob('*')) if p.is_file()}
before=stamp(original)
world=Path(cfg['world']); assert '/scratchpad/world-a-copy-' in str(world) and world.resolve()!=original.resolve()
env=os.environ.copy(); env['TEST_RUNNER_STRUCTURA_TOUR']=str(tour); env['STRUCTURA_TOUR']=str(tour)
out=Path(cfg['output']); out.mkdir(parents=True,exist_ok=True)
cmd=['xcodebuild','-quiet','-project',str(sp/'ws/Structura.xcodeproj'),'-scheme','Structura','-destination','platform=macOS,arch=arm64','-configuration','Release','-derivedDataPath',str(sp/'derived'),'-disableAutomaticPackageResolution','-skipPackageUpdates','CODE_SIGNING_ALLOWED=NO','ENABLE_TESTABILITY=YES','ONLY_ACTIVE_ARCH=YES','ARCHS=arm64','-resultBundlePath',str(out/'tour.xcresult'),'-only-testing:StructuraTests/EditorTourTests/testTour','test-without-building']
t=time.time()
with open(out/'xcodebuild.log','w') as log:
    p=subprocess.Popen(cmd,cwd=sp/'ws',env=env,stdout=log,stderr=subprocess.STDOUT)
    print(json.dumps({'pid':p.pid}),flush=True)
    code=p.wait()
after=stamp(original)
print(json.dumps({'exit':code,'seconds':round(time.time()-t),'original_unchanged':before==after,'shots':len(list(out.glob('*.png')))}))
