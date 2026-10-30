from pathlib import Path
import io,json,shutil,subprocess,sys,tarfile,hashlib
root=Path(__file__).resolve().parents[3];out=Path(__file__).resolve().parent;name=sys.argv[1]
source=root/'build/dev/reviews/memory-working-set-0334-20261030'/name/'source';assert not source.exists();source.mkdir(parents=True)
head=subprocess.check_output(['git','rev-parse','HEAD'],cwd=root,text=True).strip();paths=['dev','AGENTS.md','.swift-format','Modules','App','tools','Structura.xcodeproj','.agents','.claude'];paths=[p for p in paths if subprocess.run(['git','cat-file','-e',head+':'+p],cwd=root,stderr=subprocess.DEVNULL).returncode==0]
with tarfile.open(fileobj=io.BytesIO(subprocess.check_output(['git','archive',head,*paths],cwd=root)))as archive:archive.extractall(source)
for item in ['fixtures','libs','docs','measurements']:
 if(root/item).exists():(source/item).symlink_to(root/item,target_is_directory=True)
(source/'.git').write_text('gitdir: '+str(root/'.git')+'\n')
peer=json.loads((root/'build/dev/reviews/full-route-r512-0333-20261030/ready-smoke-sources.json').read_text());peer_source=Path(peer['source'])
for item,sha in peer['files'].items():
 assert hashlib.sha256((peer_source/item).read_bytes()).hexdigest()==sha,item
 target=source/item;target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(peer_source/item,target)
name='Modules/Shell/Tests/MemoryLifecycleMeasurementsTests.swift';shutil.copy2(root/name,source/name)
sys.path.insert(0,str(source/'tools'));from dev_runs import source_snapshot
captured=source_snapshot(source);record={'source':str(source),'parent':head,'sha256':captured['sha256'],'owned':{name:captured['files'][name]},'peers':{'R1':peer['files']},'peer_source':peer['sha256']}
(out/(sys.argv[1]+'-snapshot.json')).write_text(json.dumps(record,indent=2)+'\n');print({'source':str(source),'parent':head,'sha256':captured['sha256'],'owned':1,'peers':5})
