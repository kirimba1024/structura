#!/usr/bin/env python3
"""Reproducible structural correctness tests, NOT an engine/GPU performance benchmark.

Python 3.10+, standard library only. Executes independent scalar and bitset
hidden-face extraction, plus greedy-rectangle coverage verification.
Run: python verify_voxel_algorithms.py --output ./validation
All materials in these tests are fully opaque unit cubes. No AO, transparency,
partial block coverage, shading interpolation, smooth surfaces or LOD seam solver
is modeled. Those require separate engine-level tests.
"""
from __future__ import annotations
import argparse,csv,json,random
from pathlib import Path
from typing import Callable
Voxel = dict[tuple[int,int,int],int]
Face = tuple[int,int,int,int,int] # normal axis, sign, plane, u, v

def sample(world:Voxel, p:tuple[int,int,int])->int:
    return world.get(p,0)

def scalar_faces(world:Voxel,n:int)->dict[Face,int]:
    result={}
    for x in range(n):
        for y in range(n):
            for z in range(n):
                p=(x,y,z); material=sample(world,p)
                if not material: continue
                for axis in range(3):
                    u,v=p[(axis+1)%3],p[(axis+2)%3]
                    for sign in (-1,1):
                        q=list(p);q[axis]+=sign
                        if sample(world,tuple(q))==0:
                            face=(axis,sign,p[axis]+(sign>0),u,v)
                            result[face]=material
    return result

def bitset_faces(world:Voxel,n:int)->dict[Face,int]:
    """Independent occupancy extraction along each axis; includes one-cell halo."""
    result={};interior=((1<<n)-1)<<1
    for axis in range(3):
        for u in range(n):
            for v in range(n):
                coords=[0,0,0];coords[(axis+1)%3]=u;coords[(axis+2)%3]=v
                occupancy=0
                for j in range(n+2):
                    coords[axis]=j-1
                    if sample(world,tuple(coords)):occupancy|=1<<j
                for sign,neighbor in ((1,occupancy>>1),(-1,occupancy<<1)):
                    visible=occupancy & ~neighbor & interior
                    while visible:
                        bit=visible & -visible;j=bit.bit_length()-1
                        coords[axis]=j-1
                        result[(axis,sign,j-1+(sign>0),u,v)]=sample(world,tuple(coords))
                        visible^=bit
    return result

def greedy_cover(faces:dict[Face,int],n:int)->tuple[int,dict[Face,int]]:
    planes={}
    for (axis,sign,plane,u,v),m in faces.items():
        planes.setdefault((axis,sign,plane),{})[(u,v)]=m
    expanded={};count=0
    for (axis,sign,plane),cells in planes.items():
        remaining=dict(cells)
        for v in range(n):
            for u in range(n):
                material=remaining.get((u,v),0)
                if not material:continue
                width=1
                while u+width<n and remaining.get((u+width,v))==material:width+=1
                height=1
                while v+height<n and all(remaining.get((u+k,v+height))==material for k in range(width)):
                    height+=1
                count+=1
                for j in range(v,v+height):
                    for i in range(u,u+width):
                        key=(axis,sign,plane,i,j)
                        assert key not in expanded,'Duplicate covered face'
                        expanded[key]=material
                        assert remaining.pop((i,j))==material
        assert not remaining,'Uncovered face'
    return count,expanded

def make(n:int,f:Callable[[int,int,int],int],halo:Callable[[int,int,int],int]|None=None)->Voxel:
    w={}
    for x in range(-1,n+1):
        for y in range(-1,n+1):
            for z in range(-1,n+1):
                inside=0<=x<n and 0<=y<n and 0<=z<n
                m=f(x,y,z) if inside else (halo(x,y,z) if halo else 0)
                if m:w[(x,y,z)]=m
    return w

def validate(name:str,w:Voxel,n:int)->dict:
    a=scalar_faces(w,n);b=bitset_faces(w,n)
    assert a==b,(name,'scalar/bitset disagreement')
    q,expanded=greedy_cover(a,n)
    assert a==expanded,(name,'greedy changed coverage/materials')
    occupied=sum(1 for (x,y,z),m in w.items() if m and 0<=x<n and 0<=y<n and 0<=z<n)
    return dict(scene=name,N=n,opaque_voxels=occupied,naive_cube_faces=occupied*6,visible_unit_faces=len(a),greedy_quads=q,greedy_triangles=q*2,passed=True)

def run(output:Path)->dict:
    output.mkdir(parents=True,exist_ok=True);r=[]
    cases=[('empty32',32,lambda x,y,z:0,None),('solid32_air_halo',32,lambda x,y,z:1,None),('solid32_solid_halo',32,lambda x,y,z:1,lambda x,y,z:1),('occupancy_checker32',32,lambda x,y,z:1 if (x+y+z)%2==0 else 0,None),('material_checker32',32,lambda x,y,z:1+(x+y+z)%2,None),('one_voxel_thick_plane32',32,lambda x,y,z:1 if z==0 else 0,None),('hollow_shell16',16,lambda x,y,z:1 if min(x,y,z)==0 or max(x,y,z)==15 else 0,None)]
    for name,n,f,h in cases:r.append(validate(name,make(n,f,h),n))
    assert r[1]['naive_cube_faces']==196608 and r[1]['visible_unit_faces']==6144 and r[1]['greedy_quads']==6
    assert r[2]['visible_unit_faces']==0
    assert r[3]['visible_unit_faces']==r[3]['greedy_quads']==98304
    assert r[4]['visible_unit_faces']==r[4]['greedy_quads']==6144
    rng=random.Random(20260915)
    for i in range(240):
        n=1+i%8;prob=[0,.05,.25,.5,.9,1][i%6]
        def f(x,y,z):return rng.randint(1,4) if rng.random()<prob else 0
        r.append(validate(f'random_{i:03}',make(n,f,f),n))
    fields=list(r[0])
    with (output/'structural_counts.csv').open('w',newline='',encoding='utf-8-sig') as f:
        writer=csv.DictWriter(f,fieldnames=fields);writer.writeheader();writer.writerows(r)
    summary={'seed':20260915,'cases':len(r),'face_mask_agreement':len(r),'greedy_exact_coverage':len(r),'failures':0,'structured_results':r[:7],'scope':'Structural unit-cube correctness only; NOT performance measurements and NOT LOD/lighting/transparency validation.'}
    (output/'validation_summary.json').write_text(json.dumps(summary,ensure_ascii=False,indent=2),encoding='utf-8')
    return summary

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--output',type=Path,default=Path('validation'));args=parser.parse_args()
    print(json.dumps(run(args.output),ensure_ascii=False,indent=2))
