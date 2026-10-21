import datetime,hashlib,json,os,subprocess,sys,time
from pathlib import Path
out=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else Path(__file__).resolve().parent
command=['python3',str(out/'independent_verify.py')]
report={'command':command,'pid':os.getpid(),'status':'running','started_utc':datetime.datetime.now(datetime.timezone.utc).isoformat(),'reader_sha256':hashlib.sha256((out/'independent_verify.py').read_bytes()).hexdigest(),'log':str(out/'independent.log')}
path=out/'verification-run.json'
started=time.monotonic()
with (out/'independent.log').open('w') as log:
    process=subprocess.Popen(command,stdout=log,stderr=subprocess.STDOUT)
    report['reader_pid']=process.pid
    path.write_text(json.dumps(report,indent=2)+'\n')
    code=process.wait()
report.update(status='passed' if code==0 else 'failed',exit_code=code,seconds=round(time.monotonic()-started,3))
path.write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps({k:report[k] for k in ['status','reader_pid','seconds','exit_code']}))
sys.exit(code)
