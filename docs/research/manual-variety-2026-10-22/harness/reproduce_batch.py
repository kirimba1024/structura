import argparse,copy,gzip,hashlib,importlib.util,json,subprocess,time
from pathlib import Path
parser=argparse.ArgumentParser()
parser.add_argument('--repo',type=Path,required=True)
parser.add_argument('--app',type=Path,required=True)
parser.add_argument('--output',type=Path,required=True)
args=parser.parse_args()
repo=args.repo.resolve();app=args.app.resolve();folder=args.output.resolve();folder.mkdir(parents=True,exist_ok=False)
spec=importlib.util.spec_from_file_location('nbt_reader',repo/'tools/world_contracts.py');nbt=importlib.util.module_from_spec(spec);spec.loader.exec_module(nbt)
root={'DataVersion':(3,3955),'size':(9,(3,[4,1,1])),
      'palettes':(9,(9,[(10,[{'Name':(8,'minecraft:air')},{'Name':(8,'minecraft:stone')},{'Name':(8,'minecraft:chest')}]),(10,[{'Name':(8,'minecraft:air')},{'Name':(8,'minecraft:gold_block')},{'Name':(8,'minecraft:chest')}])])),
      'blocks':(9,(10,[{'pos':(9,(3,[x,0,0])),'state':(3,state),**({'nbt':(10,{'id':(8,'minecraft:chest'),'Custom':(4,9007199254740993),'Items':(9,(10,[]))})} if state==2 else {})} for x,state in enumerate([0,1,2,0])])),
      'entities':(9,(10,[])),'Foreign':(10,{'value':(2,32000),'typed_empty':(9,(4,[]))}),'author':(8,'Synthetic source author')}
def vector(x,y,z):return (10,{'x':(3,x),'y':(3,y),'z':(3,z)})
def region(x,name):return (10,{'Position':vector(x,12,20),'Size':vector(1,1,1),'BlockStatePalette':(9,(10,[{'Name':(8,name)}])),'BlockStates':(12,[0]),'TileEntities':(9,(10,[])),'Entities':(9,(10,[])),'PendingBlockTicks':(9,(10,[])),'ForeignRegion':(4,123456789)})
litematic={'Version':(3,6),'SubVersion':(3,1),'MinecraftDataVersion':(3,3955),'Metadata':(10,{'Name':(8,'A named two-part design'),'Author':(8,'Keep author'),'RegionCount':(3,2),'CustomMeta':(2,123)}),'Regions':(10,{'Left wing':region(-10,'minecraft:stone'),'Right wing':region(-9,'minecraft:gold_block')}),'ForeignRoot':(4,42)}
def write(name,value):p=folder/name;p.write_bytes(gzip.compress(nbt.encode(value),mtime=0));return p
source=write('variants.nbt',root);lite=write('two-regions.litematic',litematic)
source_hash={str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in [source,lite]};results=[]
def case(name,command,input,suffix,extra=()):
    output=folder/(name+'.'+suffix);args=[str(app),'--batch',command,'--input',str(input),'--output',str(output),*extra];started=time.monotonic()
    p=subprocess.Popen(args,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    try:stdout,stderr=p.communicate(timeout=30)
    except subprocess.TimeoutExpired:p.kill();stdout,stderr=p.communicate()
    result={'name':name,'command':args,'pid':p.pid,'exit_code':p.returncode,'seconds':round(time.monotonic()-started,3),'stdout':stdout.decode(errors='replace'),'stderr':stderr.decode(errors='replace'),'output_exists':output.exists()}
    if p.returncode==0 and output.exists() and suffix in ['nbt','litematic']:
        value=nbt.decode(gzip.decompress(output.read_bytes()))
        result['shape']={k:value.get(k) for k in ['size','Foreign','author','Metadata','ForeignRoot'] if k in value}
        result['has_alternate_palettes']='palettes' in value
        result['regions']=list(value.get('Regions',(10,{}))[1])
        result['root_keys']=list(value)
    results.append(result);(folder/'results.json').write_text(json.dumps(results,indent=2))
    print(json.dumps({k:result.get(k) for k in ['name','exit_code','stdout','stderr','has_alternate_palettes','regions','root_keys']}),flush=True)
    return result
case('fill-control','fill',source,'nbt',['--selection','1,0,0:1,0,0','--block','dirt'])
case('trim-variants','trim',source,'nbt')
case('cleanup-variants','cleanup',source,'nbt')
case('strict-conversion-variants','convert',source,'litematic')
case('largest-variants','largest',source,'nbt')
case('trim-two-regions','trim',lite,'litematic')
case('fill-two-regions-control','fill',lite,'litematic',['--selection','0,0,0:0,0,0','--block','dirt'])
case('convert-two-regions-control','convert',lite,'litematic')
case('trim-named-region','trim',lite,'litematic',['--region','Left wing'])
case('missing-region','analyze',lite,'json',['--region','not present'])
case('out-of-range-palette','analyze',source,'json',['--palette','7'])
case('components-empty','components',source,'nbt',['--minimum-part','9999'])
(folder/'source-preservation.json').write_text(json.dumps({'unchanged':all(hashlib.sha256(Path(p).read_bytes()).hexdigest()==h for p,h in source_hash.items()),'before':source_hash},indent=2))
