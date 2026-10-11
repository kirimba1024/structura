import gc,gzip,itertools,json
from pathlib import Path
from amulet.api.block import Block
from structura_core.bedrock_translation import _Bridge

root=Path(__file__).resolve().parents[2]
catalog=json.loads((root/'Modules/Engine/Formats/Sources/BlockStates.json').read_text())['blocks']
latest=json.loads(gzip.decompress((root/'Modules/Engine/Formats/Sources/BedrockStates.json.gz').read_bytes()))['states']
manager=_Bridge('java',(1,21,0)).manager
versions={}
for version in manager.version_numbers('bedrock'):
 schema=manager.get_version('bedrock',version)
 if 0 < schema.data_version < 18153475: versions[schema.data_version]=version
output={}
for number,version in sorted(versions.items()):
 bridge=_Bridge('java',(1,21,0));schema=bridge.manager.get_version('bedrock',version)
 entries={}
 for name in schema.block.base_names('minecraft',force_blockstate=True):
  spec=schema.block.get_specification('minecraft',name,force_blockstate=True)
  keys=sorted(spec.valid_properties)
  for values in itertools.product(*(spec.valid_properties[k] for k in keys)):
   block=Block('minecraft',name,dict(zip(keys,values)))
   bridge.get_raw=lambda p: ([(schema,block)],None) if p==(0,0,0) else ([],None)
   bridge.losses.clear()
   try:
    blocks,_=bridge.convert((0,0,0));target=blocks[0];definition=catalog.get(target.namespaced_name)
    if not definition:continue
    properties={**definition['defaults'],**{k:str(v) for k,v in target.properties.items()}}
    if any(k not in definition['properties'] or v not in definition['properties'][k] for k,v in properties.items()):continue
    key=block.namespaced_name+'['+','.join(k+'='+v.to_snbt() for k,v in zip(keys,values))+']'
    state=target.namespaced_name+('['+','.join(k+'='+properties[k] for k in sorted(properties))+']' if properties else '')
    entries[key]={'state':state,'warnings':list(bridge.losses)}
   except (ValueError,KeyError,NotImplementedError):pass
 overrides={key:value for key,value in entries.items() if latest.get(key)!=value}
 output[str(number)]={'overrides':overrides,'absent':sorted(set(latest)-set(entries))}
 print(number,version,len(entries),len(overrides),flush=True)
 del bridge;gc.collect()
(root/'Modules/Engine/Formats/Sources/BedrockHistorical.json.gz').write_bytes(gzip.compress(json.dumps(output,sort_keys=True,separators=(',',':')).encode(),mtime=0))
