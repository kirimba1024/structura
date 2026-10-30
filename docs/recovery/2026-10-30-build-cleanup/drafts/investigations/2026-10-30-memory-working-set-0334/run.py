from pathlib import Path
from types import SimpleNamespace
import fcntl,json,sys
root=Path(__file__).resolve().parents[3];out=Path(__file__).resolve().parent;name=sys.argv[1];mode=sys.argv[2]
snapshot=json.loads((out/(name+'-snapshot.json')).read_text());source=Path(snapshot['source']);sys.path.insert(0,str(source/'tools'));import dev
from dev_runs import execute,source_snapshot
assert source_snapshot(source)['sha256']==snapshot['sha256']
def steps(run):
 (out/(name+'-'+mode+'-run.json')).write_text(json.dumps({'directory':str(run),'source':snapshot['sha256']},indent=2)+'\n')
 variants=[False]if mode=='debug'else[True]if mode=='asan'else[False,True]
 for asan in variants:
  variant='debug'+('-asan'if asan else'');folder=run/variant;folder.mkdir()
  for label,command,codes in dev.steps_for(SimpleNamespace(command='test',groups=['MemoryLifecycleMeasurementsTests'],configuration='Debug',asan=asan),folder):
   if '-derivedDataPath'in command:command[command.index('-derivedDataPath')+1]=str(root/'build/dev/reviews/memory-working-set-0334-20261030/compiler-cache'/('xcode-'+variant))
   yield variant+'-'+label,command,codes
with(root/'build/dev/runner.lock').open('a')as lock:
 print('Waiting for shared runner: R2 native cycle '+mode,flush=True);fcntl.flock(lock,fcntl.LOCK_EX)
 raise SystemExit(execute(source,root/'build/dev','0334 native memory cycle '+mode,steps))
