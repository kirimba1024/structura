import sys,os,zlib,struct,time
world,bx,bz=sys.argv[1],int(sys.argv[2]),int(sys.argv[3])
assert '/scratchpad/world-a-copy-' in world
cx,cz=bx>>4,bz>>4; rx,rz=cx>>5,cz>>5; idx=(cx&31)+32*(cz&31)
p=os.path.join(world,'region','r.%d.%d.mca'%(rx,rz))
data=bytearray(open(p,'rb').read())
off=int.from_bytes(data[idx*4:idx*4+3],'big'); cnt=data[idx*4+3]
start=off*4096; ln=int.from_bytes(data[start:start+4],'big'); comp=data[start+4]
raw=bytearray(zlib.decompress(bytes(data[start+5:start+4+ln])))
k=raw.find(b'\x04\x00\x0aLastUpdate')
old=struct.unpack('>q',raw[k+13:k+21])[0]
raw[k+13:k+21]=struct.pack('>q',old+1200)
new=zlib.compress(bytes(raw))
blob=struct.pack('>I',len(new)+1)+bytes([2])+new
need=(len(blob)+4095)//4096
if need<=cnt:
    data[start:start+len(blob)]=blob
    data[start+len(blob):start+cnt*4096]=b'\0'*(cnt*4096-len(blob))
else:
    pad=(-len(data))%4096; data+=b'\0'*pad; noff=len(data)//4096
    data+=blob+b'\0'*((-len(blob))%4096)
    data[idx*4:idx*4+4]=noff.to_bytes(3,'big')+bytes([need])
data[4096+idx*4:4096+idx*4+4]=int(time.time()).to_bytes(4,'big')
open(p,'wb').write(bytes(data))
print('touched',p,'chunk',cx,cz,'LastUpdate',old,'->',old+1200)
