import sys,os,glob,zlib,collections
root=sys.argv[1]
targets=[os.path.basename(p) for p in glob.glob(root+'/entities/*.mca') if os.path.getsize(p)==0]
tot=collections.Counter(); per={}
for name in sorted(targets):
    p=root+'/region/'+name
    if not os.path.exists(p) or os.path.getsize(p)<8192: continue
    data=open(p,'rb').read(); c=collections.Counter()
    for i in range(1024):
        off=int.from_bytes(data[i*4:i*4+3],'big')
        if off==0: continue
        start=off*4096; ln=int.from_bytes(data[start:start+4],'big')
        raw=zlib.decompress(data[start+5:start+4+ln])
        k=raw.find(b'\x08\x00\x06Status')
        if k<0: c['?']+=1; continue
        n=int.from_bytes(raw[k+9:k+11],'big'); s=raw[k+11:k+11+n].decode()
        c[s.replace('minecraft:','')]+=1
    per[name]=c; tot.update(c)
print(dict(tot))
for n,c in per.items(): print(n,c.get('full',0))
