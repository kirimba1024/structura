#!/usr/bin/env python3
"""Deterministic structural tests; not engine or GPU performance benchmarks.
Run: python verify_simple_first.py --output validation.json
"""
from __future__ import annotations
import argparse, hashlib, itertools, json, random
from collections import Counter
from pathlib import Path

DIRS=((1,0,0),(-1,0,0),(0,1,0),(0,-1,0),(0,0,1),(0,0,-1))

def add(a,b): return tuple(x+y for x,y in zip(a,b))
def points(n): return itertools.product(range(n), repeat=3)
def inside(p,n): return all(0<=x<n for x in p)
def faces_at(world,p):
    v=world.get(p,0)
    return {(p,d):v for d in DIRS if v and not world.get(add(p,d),0)}
def all_faces(world):
    out={}
    for p in world: out.update(faces_at(world,p))
    return out

def reduce_level(level,n):
    """Descriptor is ONLY (any_occupied, all_opaque), not a full LOD mesh."""
    out={}
    for p in points(n//2):
        ch=[level[tuple(2*p[i]+b[i] for i in range(3))] for b in points(2)]
        out[p]=(any(x[0] for x in ch),all(x[1] for x in ch))
    return out

def full_pyramid(world,n):
    levels=[{p:(bool(world.get(p,0)),bool(world.get(p,0))) for p in points(n)}]
    while n>1:
        levels.append(reduce_level(levels[-1],n));n//=2
    return levels

def execute(seed=20260915):
    rng=random.Random(seed); counts=Counter(); digest=hashlib.sha256(); observations={}
    def check(condition,family):
        if not condition: raise AssertionError(family)
        counts[family]+=1
    # Exact incremental surface update: a local face representation, NOT arbitrary greedy meshes.
    for n in (3,5,8):
        w={p:(rng.randrange(1,5) if rng.random()<0.6 else 0) for p in points(n)}
        inc=all_faces(w)
        for batch in range(60):
            edited=set()
            for _ in range(rng.randint(1,n*n)):
                p=tuple(rng.randrange(n) for _ in range(3)); val=rng.randrange(5)
                if w[p]!=val: edited.add(p);w[p]=val
            affected=edited|{add(p,d) for p in edited for d in DIRS}
            for p in affected:
                for d in DIRS: inc.pop((p,d),None)
                inc.update(faces_at(w,p))
            check(inc==all_faces(w),'incremental_surface_vs_full')
            digest.update(str(sorted(inc.items())).encode())
    # Dirty flags + sparse work list: repeat marks do not duplicate work.
    for trial in range(100):
        flags=[False]*257;todo=[];marks=[rng.randrange(257) for _ in range(1000)]
        for i in marks:
            if not flags[i]: flags[i]=True;todo.append(i)
        check(len(todo)==len(set(marks)) and set(todo)==set(marks),'dirty_list_dedup')
        for i in sorted(todo): flags[i]=False
        todo.clear();check(not any(flags),'dirty_phase_finished')
    # Word extraction, including full-width masks and cross-word carries in the +x direction.
    for n in (1,2,7,31,32,63,64,65,129):
        for trial in range(40):
            occ=[rng.randrange(2) for _ in range(n)];w=64
            words=[sum(occ[i+j]<<j for j in range(min(w,n-i))) for i in range(0,n,w)]
            got=[]
            for k,x in enumerate(words):
                used=min(w,n-k*w);valid=(1<<used)-1
                nxt=(words[k+1]&1) if k+1<len(words) else 0
                nb=(x>>1)|(nxt<<(w-1))
                mask=x&~nb&valid
                while mask:
                    low=mask&-mask;bit=low.bit_length()-1;got.append(k*w+bit);mask^=low
            expected=[i for i in range(n) if occ[i] and (i+1==n or not occ[i+1])]
            check(got==expected,'word_mask_vs_scalar')
    # Hierarchical equality early-out, exact for the chosen descriptor.
    n=8;w={p:rng.randrange(2) for p in points(n)};levels=full_pyramid(w,n)
    parent_visits=0;unconditional_bound=0
    for batch in range(250):
        changed=set()
        for _ in range(rng.randint(1,20)):
            p=tuple(rng.randrange(n) for _ in range(3));v=rng.randrange(2)
            if w[p]!=v: w[p]=v;levels[0][p]=(bool(v),bool(v));changed.add(p)
        current=changed
        for li in range(1,len(levels)):
            candidates={tuple(v//2 for v in p) for p in current};next_changes=set()
            for p in candidates:
                ch=[levels[li-1][tuple(2*p[i]+b[i] for i in range(3))] for b in points(2)]
                desc=(any(x[0] for x in ch),all(x[1] for x in ch));parent_visits+=1
                if desc!=levels[li][p]: levels[li][p]=desc;next_changes.add(p)
            current=next_changes
        check(levels==full_pyramid(w,n),'summary_early_stop_vs_full')
        unconditional_bound+=len(changed)*3
    observations['summary_parent_visits']=parent_visits
    observations['loose_leaf_count_times_depth_bound']=unconditional_bound
    # Toroidal clipmap content overlap, not modulo-address collision behavior.
    for n in (2,4,6):
        original=set(points(n))
        for shift in itertools.product(range(-n-1,n+2,2),repeat=3):
            translated={add(p,shift) for p in original}
            exposed=n**3-len(original&translated)
            formula=n**3
            overlap=1
            for d in shift: overlap*=max(0,n-abs(d))
            check(exposed==formula-overlap,'clipmap_refill_volume')
    # Correct Euclidean chunk addressing across origin and negative coordinates.
    for n in (3,8,16,32):
        for x in range(-1000,1001):
            q,r=divmod(x,n)
            check(q*n+r==x and 0<=r<n,'negative_coordinate_divmod')
    # Local-read dependency closure: an AO-like radius-one 3D stencil includes corner chunks.
    n=8;m=4
    for p in ((3,3,3),(0,0,0),(4,4,4),(7,7,7)):
        deps={tuple(q[i]//m for i in range(3)) for d in itertools.product((-1,0,1),repeat=3) if inside(q:=add(p,d),n)}
        if p==(3,3,3): check(len(deps)==8,'diagonal_halo_dependency')
        check(tuple(x//m for x in p) in deps,'stencil_contains_owner')
    # Hysteresis is deterministic but stateful; thresholds not the same as one stateless cutoff.
    fine=False;transitions=0
    for e in [1.9,2.1,2.0,1.95,2.05]*40:
        old=fine
        if not fine and e>2.2: fine=True
        elif fine and e<1.8: fine=False
        transitions+=(old!=fine)
    check(transitions==0,'hysteresis_band_no_chatter')
    # Surface count oracle for solid cube; internal uniform sections can still expose outer faces.
    for n in (1,2,4,8):
        solid={p:1 for p in points(n)}
        check(len(all_faces(solid))==6*n*n,'solid_cube_surface_count')
    return {'seed':seed,'checks_by_family':dict(counts),'total_checks':sum(counts.values()),
            'checksum':digest.hexdigest(),'observations_not_benchmarks':observations,
            'scope':'Finite opaque categorical voxels; exact local faces; two-bit summaries; addressing and worklist logic.',
            'not_tested':['C++/Rust implementation performance','GPU timing or synchronization','greedy partial-remesh equivalence','LOD material/light/error descriptors','LOD transition meshes','real engine memory pressure or streaming races']}

if __name__=='__main__':
    ap=argparse.ArgumentParser();ap.add_argument('--output',default='validation.json');a=ap.parse_args()
    first=execute();second=execute()
    if first!=second: raise AssertionError('Replay mismatch')
    first['same_seed_replay_identical']=True
    Path(a.output).write_text(json.dumps(first,ensure_ascii=False,indent=2),encoding='utf8')
    print(json.dumps(first,ensure_ascii=False,indent=2))
