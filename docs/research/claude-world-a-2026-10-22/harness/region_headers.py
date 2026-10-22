import sys,os,glob,collections,struct
root=sys.argv[1]
stats=collections.Counter(); bad=[]
for p in sorted(glob.glob(root+'/region/*.mca')):
    size=os.path.getsize(p)
    if size==0: stats['zero-byte files']+=1; continue
    with open(p,'rb') as f:
        head=f.read(8192)
        if len(head)<8192: stats['truncated header']+=1; continue
        for i in range(1024):
            off=int.from_bytes(head[i*4:i*4+3],'big'); cnt=head[i*4+3]
            if off==0 and cnt==0: continue
            stats['entries']+=1
            if off<2 or (off+cnt)*4096>size: stats['entry beyond file']+=1; bad.append((os.path.basename(p),i)); continue
            f.seek(off*4096); h=f.read(5)
            if len(h)<5: stats['short chunk header']+=1; continue
            ln=int.from_bytes(h[:4],'big'); comp=h[4]
            if comp&128: stats['external .mcc']+=1
            elif comp not in (1,2,3,4): stats['unknown compression %d'%comp]+=1
            elif ln==0 or ln>cnt*4096: stats['bad length']+=1
            else: stats['compression %d'%comp]+=1
print(dict(stats)); print(bad[:10])
