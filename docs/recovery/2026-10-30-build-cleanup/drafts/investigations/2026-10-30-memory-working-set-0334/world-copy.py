from pathlib import Path
import argparse,datetime,hashlib,importlib.util,json,os,sys
root=Path(__file__).resolve().parents[3]
spec=importlib.util.spec_from_file_location('r512_copy',root/'tools/r512-route.py');copy=importlib.util.module_from_spec(spec);spec.loader.exec_module(copy)
p=argparse.ArgumentParser();p.add_argument('mode',choices=['prepare','verify']);p.add_argument('--source',type=Path);p.add_argument('--output',type=Path,required=True);a=p.parse_args();out=a.output.resolve()
marker='.structura-memory-copy';owner=b'Structura memory measurement copy 1\n'
if a.mode=='prepare':
 assert a.source is not None
 manifest,record=copy.prepare(a.source,out)
 original,world=copy.owned_world(record)
 target=world/marker
 assert not target.exists()
 target.write_bytes(owner)
 m={'command':[sys.executable]+sys.argv,'pid':os.getpid(),'date':datetime.datetime.now(datetime.timezone.utc).isoformat(),'purpose':'R2 native-map memory on an independent temporary world','source':str(original),'world':str(world),'copy_manifest':str(manifest),'input_sha256':record['input_sha256'],'input_bytes':record['input_bytes'],'marker':marker,'marker_sha256':hashlib.sha256(owner).hexdigest(),'status':'prepared'}
 copy.write_json(out/'memory-world.json',m)
 print({'world':str(world),'status':'prepared','input_bytes':m['input_bytes']})
else:
 m=json.loads((out/'memory-world.json').read_text());record=json.loads(Path(m['copy_manifest']).read_text());original,world=copy.owned_world(record)
 assert str(world)==m['world']and(world/marker).read_bytes()==owner
 verified=copy.verify(Path(m['copy_manifest']));expected={**record['files'],marker:{'bytes':len(owner),'sha256':hashlib.sha256(owner).hexdigest()}}
 assert verified['world_files']==dict(sorted(expected.items())),'The temporary source world was implicitly written'
 verified.update(copy_world_unchanged=True,command=[sys.executable]+sys.argv)
 copy.write_json(out/'memory-world-verified.json',verified)
 print({'status':'verified','original_unchanged':True,'copy_unchanged':True,'input_sha256':m['input_sha256']})
