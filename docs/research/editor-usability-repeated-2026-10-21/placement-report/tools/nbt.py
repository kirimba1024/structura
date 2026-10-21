import gzip, struct, sys, zlib
def read(b):
    p=[0]
    def u(fmt):
        v=struct.unpack_from('>'+fmt,b,p[0]); p[0]+=struct.calcsize('>'+fmt); return v[0]
    def s():
        n=u('H'); v=b[p[0]:p[0]+n].decode('utf-8','replace'); p[0]+=n; return v
    def tag(t):
        if t==1: return u('b')
        if t==2: return u('h')
        if t==3: return u('i')
        if t==4: return u('q')
        if t==5: return u('f')
        if t==6: return u('d')
        if t==7: n=u('i'); v=b[p[0]:p[0]+n]; p[0]+=n; return v
        if t==8: return s()
        if t==9:
            et=u('b'); n=u('i'); return [tag(et) for _ in range(n)]
        if t==10:
            d={}
            while True:
                et=u('b')
                if et==0: return d
                k=s(); d[k]=tag(et)
        if t==11: n=u('i'); v=struct.unpack_from('>%di'%n,b,p[0]); p[0]+=4*n; return list(v)
        if t==12: n=u('i'); v=struct.unpack_from('>%dq'%n,b,p[0]); p[0]+=8*n; return list(v)
        raise ValueError(t)
    t=u('b'); s(); return tag(t)
def load_file(path):
    data=open(path,'rb').read()
    if data[:2]==b'\x1f\x8b': data=gzip.decompress(data)
    return read(data)
def region_chunks(path):
    data=open(path,'rb').read()
    out={}
    for i in range(1024):
        off=int.from_bytes(data[i*4:i*4+3],'big'); cnt=data[i*4+3]
        if off==0: continue
        start=off*4096; ln=int.from_bytes(data[start:start+4],'big'); comp=data[start+4]
        raw=data[start+5:start+4+ln]
        if comp==2: raw=zlib.decompress(raw)
        elif comp==1: raw=gzip.decompress(raw)
        else: continue
        out[(i%32,i//32)]=read(raw)
    return out
