import itertools,json,gzip
from pathlib import Path
from amulet_nbt import StringTag
from structura_core.bedrock_translation import _Bridge
from amulet.api.block import Block
root=Path(__file__).resolve().parents[2]
catalog=json.loads((root/'Modules/Engine/Formats/Sources/BlockStates.json').read_text())['blocks']
bridge=_Bridge('java',(1,21,0));bed=bridge.manager.get_version('bedrock',(1,21,0))
entries={}; unsupported=0; contextual=0
for name in bed.block.base_names('minecraft',force_blockstate=True):
 spec=bed.block.get_specification('minecraft',name,force_blockstate=True)
 keys=sorted(spec.valid_properties)
 for vals in itertools.product(*(spec.valid_properties[k] for k in keys)):
  block=Block('minecraft',name,dict(zip(keys,vals)))
  bridge.get_raw=lambda p: ([(bed,block)],None) if p==(0,0,0) else ([],None)
  bridge.losses.clear()
  try:
   outputs,nbt=bridge.convert((0,0,0));target=outputs[0];definition=catalog.get(target.namespaced_name)
   if not definition: continue
   props={**definition['defaults'],**{k:str(v) for k,v in target.properties.items()}}
   if any(k not in definition['properties'] or v not in definition['properties'][k] for k,v in props.items()):continue
   key=block.namespaced_name+'['+','.join(k+'='+v.to_snbt() for k,v in zip(keys,vals))+']'
   state=target.namespaced_name+('['+','.join(k+'='+props[k] for k in sorted(props))+']' if props else '')
   losses=list(bridge.losses)
   if losses:contextual+=1
   entries[key]={'state':state,'warnings':losses}
  except (ValueError,KeyError,NotImplementedError):unsupported+=1
out={'bedrockVersion':bed.data_version,'javaVersion':3955,'states':entries}
(root/'Modules/Engine/Formats/Sources/BedrockStates.json.gz').write_bytes(gzip.compress(json.dumps(out,sort_keys=True,separators=(',',':')).encode(),mtime=0))
print(len(entries),contextual,unsupported,flush=True)
