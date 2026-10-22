import argparse
import copy
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import time

parser=argparse.ArgumentParser(description="Reproduce the confirmed batch findings on synthetic inputs")
parser.add_argument('--app',required=True,type=Path)
parser.add_argument('--output',required=True,type=Path)
args=parser.parse_args()
app=args.app.resolve(); output=args.output.resolve()
output.mkdir(parents=True,exist_ok=False)
repo=next(parent for parent in Path(__file__).resolve().parents if (parent/'tools/world_contracts.py').exists())
spec=importlib.util.spec_from_file_location('independent_nbt',repo/'tools/world_contracts.py')
nbt=importlib.util.module_from_spec(spec);spec.loader.exec_module(nbt)
root={'DataVersion':(3,3955),'size':(9,(3,[2,1,1])),'palette':(9,(10,[{'Name':(8,'minecraft:stone')}])),
      'blocks':(9,(10,[{'pos':(9,(3,[0,0,0])),'state':(3,0)},{'pos':(9,(3,[1,0,0])),'state':(3,0)}])),
      'entities':(9,(10,[])),'Foreign':(4,9007199254740993)}
def write(name,value):
    file=output/name;file.write_bytes(gzip.compress(nbt.encode(value),mtime=0));return file
source=write('source.nbt',root)
broken=copy.deepcopy(root);broken['blocks']=(8,'unrecognized block payload');malformed=write('malformed.nbt',broken)
source_hashes={str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in [source,malformed]}
results=[]
def run(name,command,input,suffix,extra=()):
    destination=output/(name+'.'+suffix)
    command=[str(app),'--batch',command,'--input',str(input),'--output',str(destination),*extra]
    started=time.monotonic()
    with (output/(name+'.log')).open('wb') as log:
        process=subprocess.Popen(command,stdout=log,stderr=subprocess.STDOUT)
        try: code=process.wait(timeout=30)
        except subprocess.TimeoutExpired:
            process.kill();process.wait();code=-1
    record={'name':name,'command':command,'pid':process.pid,'exit_code':code,'seconds':round(time.monotonic()-started,3),'log':str(output/(name+'.log')),'destination':str(destination),'output_exists':destination.exists()}
    results.append(record)
    (output/'commands.json').write_text(json.dumps(results,indent=2))
    return record,destination
bad_analysis,_=run('malformed-analyze','analyze',malformed,'json')
bad_fill,bad_output=run('malformed-fill','fill',malformed,'nbt')
wrong_format,litematic=run('fill-as-litematic','fill',source,'litematic')
wrong_suffix,_=run('fill-as-garbage','fill',source,'garbage')
good_format,converted=run('convert-as-litematic','convert',source,'litematic',['--allow-loss'])
unknown,_=run('unknown-block','fill',source,'nbt',['--block','minecraft:this_block_does_not_exist'])
existing=output/'keep-existing.nbt';existing.write_bytes(b'KEEP ME')
existing_before=hashlib.sha256(existing.read_bytes()).hexdigest()
existing_result,_=run('keep-existing','convert',source,'nbt')
def read(file): return nbt.decode(gzip.decompress(file.read_bytes()))
written=read(bad_output) if bad_output.exists() else {}
mislabelled=read(litematic) if litematic.exists() else {}
proper=read(converted) if converted.exists() else {}
summary={
    'malformed_accepted_and_replaced':bad_analysis['exit_code']==0 and bad_fill['exit_code']==0 and written.get('blocks',(None,None))[0]==9,
    'litematic_payload_is_vanilla':wrong_format['exit_code']==0 and 'blocks' in mislabelled and 'Regions' not in mislabelled,
    'unsupported_suffix_accepted':wrong_suffix['exit_code']==0,
    'control_convert_has_regions':good_format['exit_code']==0 and 'Regions' in proper,
    'control_unknown_block_rejected':unknown['exit_code']!=0 and not unknown['output_exists'],
    'control_existing_output_preserved':existing_result['exit_code']!=0 and hashlib.sha256(existing.read_bytes()).hexdigest()==existing_before,
    'sources_unchanged':all(hashlib.sha256(Path(p).read_bytes()).hexdigest()==h for p,h in source_hashes.items()),
    'commands':len(results)
}
summary['status']='defects_reproduced' if all(v for k,v in summary.items() if isinstance(v,bool)) else 'different_result'
(output/'result.json').write_text(json.dumps(summary,indent=2))
print(json.dumps(summary,indent=2))
raise SystemExit(0 if summary['status']=='defects_reproduced' else 1)
