import gc,gzip,hashlib,itertools,json
from pathlib import Path
from amulet.api.block import Block
from structura_core.bedrock_translation import _Bridge

root=Path(__file__).resolve().parents[2]
catalog=json.loads((root/'Modules/Engine/Formats/Sources/BlockStates.json').read_text())['blocks']
manager=_Bridge('java',(1,21,0)).manager
versions={};tables={}
for version in manager.version_numbers('java'):
 schema=manager.get_version('java',version)
 if not 1519 <= schema.data_version < 3953:continue
 bridge=_Bridge('java',(1,21,0));schema=bridge.manager.get_version('java',version)
 blocks={};translations={}
 for name in schema.block.base_names('minecraft',force_blockstate=True):
  spec=schema.block.get_specification('minecraft',name,force_blockstate=True)
  keys=sorted(spec.valid_properties)
  blocks['minecraft:'+name]={'defaults':{k:str(v) for k,v in spec.default_properties.items()},'properties':{k:[str(v) for v in spec.valid_properties[k]] for k in keys}}
  for values in itertools.product(*(spec.valid_properties[k] for k in keys)):
   block=Block('minecraft',name,dict(zip(keys,values)))
   bridge.get_raw=lambda p: ([(schema,block)],None) if p==(0,0,0) else ([],None)
   bridge.losses.clear()
   key=block.namespaced_name+('['+','.join(k+'='+str(v) for k,v in zip(keys,values))+']' if keys else '')
   try:
    converted,_=bridge.convert((0,0,0));target=converted[0];definition=catalog.get(target.namespaced_name)
    if not definition:translations[key]={'state':key,'warnings':['No equivalent Java 1.21 block']};continue
    props={**definition['defaults'],**{k:str(v) for k,v in target.properties.items()}}
    if any(k not in definition['properties'] or v not in definition['properties'][k] for k,v in props.items()):
     translations[key]={'state':key,'warnings':['Unrepresentable target block properties']};continue
    state=target.namespaced_name+('['+','.join(k+'='+props[k] for k in sorted(props))+']' if props else '')
    if state!=key or bridge.losses:translations[key]={'state':state,'warnings':list(bridge.losses)}
   except (ValueError,KeyError,NotImplementedError):translations[key]={'state':key,'warnings':['No verified block translation']}
 table={'blocks':blocks,'translations':translations}
 digest=hashlib.sha256(json.dumps(table,sort_keys=True).encode()).hexdigest()[:16]
 tables[digest]=table;versions[str(schema.data_version)]=digest
 print(version,schema.data_version,len(blocks),len(translations),digest,flush=True)
 del bridge;gc.collect()
(root/'Modules/Engine/Formats/Sources/JavaHistorical.json.gz').write_bytes(gzip.compress(json.dumps({'versions':versions,'tables':tables},sort_keys=True,separators=(',',':')).encode(),mtime=0))
