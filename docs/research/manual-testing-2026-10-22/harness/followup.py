import datetime, hashlib, json, os, subprocess, time
from pathlib import Path
out=Path(__file__).resolve().parent
report_path=out/'followup-run.json'
report=json.loads((out/'run.json').read_text()); work=Path(report['workspace']); report['repeat_reason']='Correct Save call in exploration harness; confirm malformed block payload through Open and Save; finish palette captures.'
report.update(status='running',pid=os.getpid(),started_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),steps=[])
env=os.environ.copy()
for key,value in {'STRUCTURA_MANUAL_OUTPUT':str(out),'STRUCTURA_INTERFACE_SNAPSHOTS':str(out/'shots')}.items():
    env[key]=value; env['TEST_RUNNER_'+key]=value
base=['xcodebuild','-quiet','-project',str(work/'Structura.xcodeproj'),'-scheme','Structura','-destination','platform=macOS,arch=arm64','-configuration','Debug','-derivedDataPath',str(work/'derived'),'-disableAutomaticPackageResolution','-skipPackageUpdates','CODE_SIGNING_ALLOWED=NO','ENABLE_TESTABILITY=YES','ONLY_ACTIVE_ARCH=YES','ARCHS=arm64']
classes=['ManualExplorationTests']
commands=[('build',base+['build-for-testing']),('scenarios',base+['-resultBundlePath',str(out/'followup.xcresult'),'-parallel-testing-enabled','NO']+['-only-testing:StructuraTests/'+c for c in classes]+['test-without-building'])]
started=time.monotonic()
report_path.write_text(json.dumps(report,indent=2))
for name,command in commands:
    step={'name':name,'command':command,'log':str(out/('followup-'+name+'.log')),'status':'running'}; report['steps'].append(step)
    begin=time.monotonic()
    with open(step['log'],'w') as log:
        process=subprocess.Popen(command,cwd=work,env=env,stdout=log,stderr=subprocess.STDOUT)
        step['pid']=process.pid; report_path.write_text(json.dumps(report,indent=2))
        print(json.dumps(step),flush=True)
        code=process.wait()
    step.update(exit_code=code,seconds=round(time.monotonic()-begin,3),status='passed' if code==0 else 'failed')
    report_path.write_text(json.dumps(report,indent=2)); print(json.dumps(step),flush=True)
    if code: break
sources=json.loads((out/'sources.json').read_text())
report['original_product_unchanged']=all((Path('<PROJECT>')/p).exists() and hashlib.sha256((Path('<PROJECT>')/p).read_bytes()).hexdigest()==h for p,h in sources.items())
report.update(status='completed' if code==0 else 'failed',exit_code=code,seconds=round(time.monotonic()-started,3))
report['images']=len(list(out.glob('*.png')))+len(list((out/'shots').glob('*.png')))
report_path.write_text(json.dumps(report,indent=2)); print(json.dumps(report),flush=True)
raise SystemExit(code)
