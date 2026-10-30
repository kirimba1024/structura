from pathlib import Path
import json,hashlib,os,subprocess,time,shutil,zipfile
root=Path('<PROJECT>');out=Path(__file__).resolve().parent;target=out/'initial';target.mkdir(exist_ok=False);classes=target/'classes';classes.mkdir()
mc=Path.home()/'Library/Application Support/minecraft';client=mc/'versions/1.21.1/1.21.1.jar';metadata=json.loads(client.with_suffix('.json').read_text());assert hashlib.sha1(client.read_bytes()).hexdigest()==metadata['downloads']['client']['sha1'];jar=target/'client-probe.jar'
with zipfile.ZipFile(client)as original,zipfile.ZipFile(jar,'w')as copied:
 for info in original.infolist():
  if info.filename.startswith('META-INF/')and info.filename.upper().endswith(('.SF','.RSA','.DSA','.EC')):continue
  copied.writestr(info,original.read(info))
libs=[mc/'libraries'/x['downloads']['artifact']['path']for x in metadata['libraries']if'artifact'in x.get('downloads',{})];cp=os.pathsep.join(map(str,[classes,jar,*[p for p in libs if p.is_file()]]));records=[]
def run(command,name):
 start=time.monotonic()
 with(target/(name+'.log')).open('w')as log:
  p=subprocess.Popen(command,cwd=target,stdout=log,stderr=subprocess.STDOUT);code=p.wait()
 records.append({'command':command,'pid':p.pid,'exit_code':code,'seconds':time.monotonic()-start,'log':str(target/(name+'.log'))});(target/'processes.json').write_text(json.dumps(records,indent=2)+'\n');assert code==0,name
run(['javac','-cp',cp,'-d',str(classes),str(root/'tools/minecraft/ExtractCamelPose.java'),str(out/'ProbeCamelDimensions.java')],'compile')
for name in ['cgv','gjq','glk','bsu']:run(['javap','-p','-c','-classpath',cp,name],name)
run(['java','-cp',cp,'ProbeCamelDimensions'],'capture');text=(target/'capture.log').read_text().split('CAMEL_DIMENSIONS=',1)[1];data,_=json.JSONDecoder().raw_decode(text);assert len(data['profiles'])==4 and len(data['poses'])==12;data['client_sha256']=hashlib.sha256(client.read_bytes()).hexdigest();data['scope']='Native cgv standing registry/cL sitting dimensions and native ea age scale; gjq inherited glk named rotation; native fuu full rendered meshes; no world/window/download';(target/'native.json').write_text(json.dumps(data,separators=(',',':'),sort_keys=True)+'\n');print({k:v for k,v in data.items()if k in ['profiles','client_sha256']})
