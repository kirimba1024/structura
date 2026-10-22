import datetime,hashlib,json,os,subprocess,time
from pathlib import Path
out=Path(__file__).resolve().parent
report_path=out/'run.json';report=json.loads(report_path.read_text());work=Path(report['workspace'])
env=os.environ.copy()
for key,value in {'STRUCTURA_MANUAL_OUTPUT':str(out),'STRUCTURA_INTERFACE_SNAPSHOTS':str(out/'shots')}.items():env[key]=value;env['TEST_RUNNER_'+key]=value
classes=['VarietyTourTests','SearchWorkspaceTests','WorkspaceNavigationTests','MapNavigationTests','MapSlicePresentationTests','NavigationRegressionTests','ResourceBrowserWorkflowTests','ExportPublicationTests','IndividualWorkflowTests','UserConvenienceTests']
base=['xcodebuild','-quiet','-project',str(work/'Structura.xcodeproj'),'-scheme','Structura','-destination','platform=macOS,arch=arm64','-configuration','Debug','-derivedDataPath',str(work/'derived'),'-disableAutomaticPackageResolution','-skipPackageUpdates','CODE_SIGNING_ALLOWED=NO','ENABLE_TESTABILITY=YES','ONLY_ACTIVE_ARCH=YES','ARCHS=arm64']
commands=[('build',base+['build-for-testing']),('tour',base+['-resultBundlePath',str(out/'tour.xcresult'),'-parallel-testing-enabled','NO']+['-only-testing:StructuraTests/'+c for c in classes]+['test-without-building'])]
report.update(status='running',pid=os.getpid(),started_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),steps=[],harness_sha256=hashlib.sha256((work/'Modules/Shell/Tests/VarietyTourTests.swift').read_bytes()).hexdigest())
report_path.write_text(json.dumps(report,indent=2));started=time.monotonic()
for name,command in commands:
    step={'name':name,'command':command,'log':str(out/(name+'.log')),'status':'running'};report['steps'].append(step);begin=time.monotonic()
    with open(step['log'],'w') as log:
        process=subprocess.Popen(command,cwd=work,env=env,stdout=log,stderr=subprocess.STDOUT);step['pid']=process.pid;report_path.write_text(json.dumps(report,indent=2));print(json.dumps(step),flush=True);code=process.wait()
    step.update(status='passed' if code==0 else 'failed',exit_code=code,seconds=round(time.monotonic()-begin,3));report_path.write_text(json.dumps(report,indent=2));print(json.dumps(step),flush=True)
    if code:break
sources=json.loads((out/'sources.json').read_text());report['snapshot_changes']=[p for p,h in sources.items() if hashlib.sha256((work/p).read_bytes()).hexdigest()!=h]
report['harness_unchanged']=hashlib.sha256((work/'Modules/Shell/Tests/VarietyTourTests.swift').read_bytes()).hexdigest()==report['harness_sha256']
report.update(status='completed' if code==0 and not report['snapshot_changes'] else 'failed',exit_code=code,seconds=round(time.monotonic()-started,3),images=len(list(out.glob('*.png')))+len(list((out/'shots').glob('*.png'))))
report_path.write_text(json.dumps(report,indent=2));print(json.dumps({k:report[k] for k in ['status','exit_code','images','seconds','snapshot_changes','harness_unchanged']}),flush=True)
raise SystemExit(code)
