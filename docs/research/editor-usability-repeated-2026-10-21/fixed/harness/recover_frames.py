import hashlib,json,os,shutil,sys
from pathlib import Path
out=Path(__file__).resolve().parent
source=Path('/private/tmp/build/dev/reviews/world-a-usability-cdd0970d-20261021T165922Z/fixed/shots')
run=json.loads((out/'run.json').read_text())
assert run['status']=='incomplete' and run['exit_code']==0
frames=json.loads((source/'frames.json').read_text())
assert len(frames)==16 and all(not x['step_errors'] and not x['terrain_errors'] for x in frames)
assert len(list(source.glob('*.png')))==16
assert not (out/'shots').exists()
assert json.loads((out/'test-summary.json').read_text())['result']=='Passed'
records={str(p.relative_to(source)):hashlib.sha256(p.read_bytes()).hexdigest() for p in source.rglob('*') if p.is_file()}
shutil.copy2(out/'run.json',out/'run-before-artifact-recovery.json')
shutil.copytree(source,out/'shots')
assert all(hashlib.sha256((out/'shots'/p).read_bytes()).hexdigest()==h for p,h in records.items())
recovery={'command':['python3',str(Path(__file__).resolve())],'pid':os.getpid(),'result':'passed','source':str(source),'destination':str(out/'shots'),'reason':'Relative output path resolved under the XCTest working directory /private/tmp. Existing frames recovered without re-running or changing the tour.','files_sha256':records}
(out/'artifact-recovery.json').write_text(json.dumps(recovery,indent=2)+'\n')
run.update(status='completed',captured_frames=len(frames),images=[str(p.relative_to(out)) for p in sorted((out/'shots').glob('*.png'))],step_failures=[],artifact_recovery=str(out/'artifact-recovery.json'),original_capture_status='incomplete')
(out/'run.json').write_text(json.dumps(run,indent=2)+'\n')
print(json.dumps({'status':run['status'],'frames':len(frames),'files_copied':len(records),'source':str(source)}))
