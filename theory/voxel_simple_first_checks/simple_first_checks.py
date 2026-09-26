#!/usr/bin/env python3
"""Deterministic reference checks for the Simple-First Voxel Atlas.

Python 3.10+; standard library only. This is NOT an engine/GPU benchmark.
Kernels intentionally favor transparent contracts over production speed.
Run: python simple_first_checks.py [--output results.json]
"""
from __future__ import annotations

import argparse
import itertools
import json
import math
import random
import unittest
from collections import Counter
from typing import Iterable

SEED = 20260915
COUNTS: Counter[str] = Counter()
V = tuple[int, int, int]
DIRS: tuple[V, ...] = ((1,0,0),(-1,0,0),(0,1,0),(0,-1,0),(0,0,1),(0,0,-1))

def add(a: V, b: V) -> V:
    return tuple(x+y for x,y in zip(a,b))  # type: ignore[return-value]

def tile(p: V, size: int) -> V:
    return tuple(x//size for x in p)  # type: ignore[return-value]

class DirtyBits:
    """Two-level bitset for 1..4096 fixed slots, 64-bit word model.

    Single owner. pop_next uses a deterministic circular cursor. Python ints
    emulate words; Python runtime timings are not claims about native code.
    """
    def __init__(self, n: int):
        if not 1 <= n <= 4096:
            raise ValueError('n must be in 1..4096')
        self.n = n
        self.words = [0]*((n+63)//64)
        self.summary = 0
        self.cursor = 0

    def set(self, i: int) -> None:
        if not 0 <= i < self.n:
            raise IndexError(i)
        w,b = divmod(i,64)
        self.words[w] |= 1 << b
        self.summary |= 1 << w

    def discard(self, i: int) -> None:
        if not 0 <= i < self.n:
            raise IndexError(i)
        w,b = divmod(i,64)
        self.words[w] &= ~(1 << b)
        if not self.words[w]:
            self.summary &= ~(1 << w)

    def pop_next(self) -> int | None:
        if not self.summary:
            return None
        w,b = divmod(self.cursor,64)
        candidates = self.words[w] & ~((1 << b)-1)
        if not candidates:
            later = self.summary & ~((1 << (w+1))-1)
            if later:
                w = (later & -later).bit_length()-1
            else:
                w = (self.summary & -self.summary).bit_length()-1
            candidates = self.words[w]
        b = (candidates & -candidates).bit_length()-1
        i = 64*w+b
        self.discard(i)
        self.cursor = (i+1) % self.n
        return i

    def members(self) -> set[int]:
        return {i for i in range(self.n) if (self.words[i//64] >> (i%64)) & 1}

    def invariant(self) -> bool:
        actual = sum((1 << i) for i,v in enumerate(self.words) if v)
        padding = len(self.words)*64-self.n
        return actual == self.summary and (not padding or self.words[-1] >> (64-padding) == 0)


def face_reference(world: dict[V,int]) -> set[tuple[V,int,int]]:
    """Opaque full cubes only; material 0=air; no AO, lighting or models."""
    return {(p,d,m) for p,m in world.items() if m
            for d,delta in enumerate(DIRS) if not world.get(add(p,delta),0)}


def mesh_tile(world: dict[V,int], owner: V, s: int) -> set[tuple[V,int,int]]:
    """Fixed-volume kernel; independent from face_reference traversal."""
    out: set[tuple[V,int,int]] = set()
    for offset in itertools.product(range(s),repeat=3):
        p = tuple(owner[j]*s+offset[j] for j in range(3))
        m = world.get(p,0)
        if m:
            for d in range(6):
                q = tuple(p[j]+DIRS[d][j] for j in range(3))
                if world.get(q,0) == 0:
                    out.add((p,d,m))
    return out


def affected(positions: Iterable[V], dependency: Iterable[V]) -> set[V]:
    """If output(q) reads input(q+d), changes at p affect q=p-d."""
    ds = tuple(dependency)
    return {tuple(p[j]-d[j] for j in range(3)) for p in positions for d in ds}


def packed_positive_faces(occ: list[int]) -> set[int]:
    """+X faces with a carry between words; beyond both ends is air."""
    W = 64
    words = [sum(occ[i+j] << j for j in range(min(W,len(occ)-i)))
             for i in range(0,len(occ),W)]
    answer: set[int] = set()
    for i,word in enumerate(words):
        nextbit = words[i+1] & 1 if i+1 < len(words) else 0
        neighbor = (word >> 1) | (nextbit << 63)
        faces = word & ~neighbor & ((1 << W)-1)
        while faces:
            b = (faces & -faces).bit_length()-1
            answer.add(i*W+b)
            faces &= faces-1
    return answer

Box = tuple[V,V]  # half-open lower/upper coordinates

def cells(box: Box) -> set[V]:
    lo,hi = box
    return set(itertools.product(*(range(lo[i],hi[i]) for i in range(3))))


def entering_slabs(old: Box, new: Box) -> list[Box]:
    """Disjoint decomposition new\\old into <=6 half-open boxes."""
    lo,hi = new
    a = tuple(max(old[0][i],lo[i]) for i in range(3))
    b = tuple(min(old[1][i],hi[i]) for i in range(3))
    if any(a[i] >= b[i] for i in range(3)):
        return [new]
    slabs = [
        (lo,(a[0],hi[1],hi[2])),
        ((b[0],lo[1],lo[2]),hi),
        ((a[0],lo[1],lo[2]),(b[0],a[1],hi[2])),
        ((a[0],b[1],lo[2]),(b[0],hi[1],hi[2])),
        ((a[0],a[1],lo[2]),(b[0],b[1],a[2])),
        ((a[0],a[1],b[2]),(b[0],b[1],hi[2])),
    ]
    return [(x,y) for x,y in slabs if all(x[i] < y[i] for i in range(3))]

class HistogramTree:
    """8-ary tree of sufficient (A count, B count) aggregates."""
    def __init__(self, leaves: list[int]):
        n=len(leaves)
        if n < 1 or any(x not in (0,1) for x in leaves):
            raise ValueError('nonempty binary leaves required')
        size=n
        while size>1 and size%8==0:
            size//=8
        if size!=1:
            raise ValueError('leaf count must be a power of 8')
        self.levels=[[(1-x,x) for x in leaves]]
        while len(self.levels[-1])>1:
            prev=self.levels[-1]
            self.levels.append([tuple(sum(v[j] for v in prev[i:i+8]) for j in (0,1))
                                for i in range(0,len(prev),8)])

    def edit(self,i:int,value:int)->int:
        if value not in (0,1) or not 0<=i<len(self.levels[0]):
            raise ValueError('invalid edit')
        value_tuple=(1-value,value)
        if self.levels[0][i]==value_tuple:
            return 0
        self.levels[0][i]=value_tuple
        changes=1
        for lev in range(1,len(self.levels)):
            i//=8
            children=self.levels[lev-1][i*8:(i+1)*8]
            new=tuple(sum(v[j] for v in children) for j in (0,1))
            if new==self.levels[lev][i]:
                break
            self.levels[lev][i]=new
            changes+=1
        return changes

class Checks(unittest.TestCase):
    def test_dirty_reference(self):
        rng=random.Random(SEED)
        for n in (1,2,63,64,65,127,128,4095,4096):
            b=DirtyBits(n); ref:set[int]=set(); cursor=0
            for _ in range(1200):
                op=rng.randrange(4); i=rng.randrange(n)
                if op<2:
                    b.set(i);ref.add(i)
                elif op==2:
                    b.discard(i);ref.discard(i)
                else:
                    expected=min(ref,key=lambda x:(x-cursor)%n) if ref else None
                    self.assertEqual(b.pop_next(),expected)
                    if expected is not None:
                        ref.remove(expected);cursor=(expected+1)%n
                self.assertTrue(b.invariant())
                self.assertEqual(b.members(),ref)
                COUNTS['dirty_operations']+=1
        with self.assertRaises(ValueError): DirtyBits(0)

    def test_dirty_fairness_and_idempotence(self):
        b=DirtyBits(100)
        for _ in range(10000):b.set(7)
        self.assertEqual(b.members(),{7})
        self.assertEqual(b.pop_next(),7)
        for i in range(100):b.set(i)
        visited=set()
        for _ in range(100):
            b.set(0)  # continuously noisy slot does not monopolize cursor
            visited.add(b.pop_next())
        self.assertEqual(visited,set(range(100)))
        COUNTS['duplicate_marks_coalesced']=10000
        COUNTS['fair_service_slots']=100

    def test_incremental_tile_remesh(self):
        rng=random.Random(SEED+1)
        for s in (2,3,4):
            world:dict[V,int]={};meshes={}
            for _ in range(100):
                dirty:set[V]=set()
                for _ in range(rng.randrange(1,15)):
                    p=tuple(rng.randrange(-5,6) for _ in range(3)); v=rng.randrange(3)
                    if world.get(p,0)==v:
                        continue
                    if v:world[p]=v
                    else:world.pop(p,None)
                    dirty.update(tile(q,s) for q in affected([p],((0,0,0),)+DIRS))
                for owner in sorted(dirty):
                    meshes[owner]=mesh_tile(world,owner,s)
                actual=set().union(*meshes.values()) if meshes else set()
                self.assertEqual(actual,face_reference(world))
                COUNTS['incremental_remesh_batches']+=1
        # Face-only dependency misses a diagonal input for an AO-style stencil.
        p=(0,0,0); diagonal_output=(-1,-1,-1)
        self.assertNotIn(diagonal_output,affected([p],((0,0,0),)+DIRS))
        self.assertIn(diagonal_output,affected([p],itertools.product((-1,0,1),repeat=3)))
        COUNTS['deliberate_invalidation_counterexamples']=1

    def test_bitfaces(self):
        rng=random.Random(SEED+2)
        for n in (1,2,63,64,65,127,128,129,255,256,257):
            variants=[[0]*n,[1]*n,[i%2 for i in range(n)]]
            variants += [[rng.randrange(2) for _ in range(n)] for _ in range(80)]
            for occ in variants:
                expected={i for i in range(n) if occ[i] and (i+1==n or not occ[i+1])}
                self.assertEqual(packed_positive_faces(occ),expected)
                COUNTS['word_boundary_cases']+=1

    def test_entering_slabs(self):
        rng=random.Random(SEED+3)
        for _ in range(800):
            n=rng.randrange(1,9)
            origin=tuple(rng.randrange(-10,11) for _ in range(3))
            delta=tuple(rng.randrange(-10,11) for _ in range(3))
            old=(origin,tuple(x+n for x in origin))
            lower=add(origin,delta);new=(lower,tuple(x+n for x in lower))
            decomposition=entering_slabs(old,new)
            sets=[cells(b) for b in decomposition]
            actual=set().union(*sets) if sets else set()
            expected=cells(new)-cells(old)
            self.assertEqual(actual,expected)
            self.assertEqual(sum(map(len,sets)),len(actual))
            overlap=1
            for d in delta:overlap*=max(0,n-abs(d))
            self.assertEqual(len(actual),n**3-overlap)
            self.assertLessEqual(len(decomposition),6)
            COUNTS['window_difference_cases']+=1

    def test_plane_bounds(self):
        rng=random.Random(SEED+4)
        for _ in range(2000):
            c=tuple(rng.randrange(-20,21) for _ in range(3))
            e=tuple(rng.randrange(0,10) for _ in range(3))
            n=tuple(rng.randrange(-5,6) for _ in range(3));d=rng.randrange(-20,21)
            s=sum(n[i]*c[i] for i in range(3))+d
            r=sum(abs(n[i])*e[i] for i in range(3))
            corners=[tuple(c[i]+sign[i]*e[i] for i in range(3))
                     for sign in itertools.product((-1,1),repeat=3)]
            values=[sum(n[i]*v[i] for i in range(3))+d for v in corners]
            self.assertEqual((s-r,s+r),(min(values),max(values)))
            if s-r>=0:
                for _ in range(3):
                    child=tuple(rng.randrange(c[i]-e[i],c[i]+e[i]+1) for i in range(3))
                    self.assertGreaterEqual(sum(n[i]*child[i] for i in range(3))+d,0)
            COUNTS['aabb_plane_cases']+=1

    def test_direction_ranges(self):
        # Plane separation, not radial cone approximations; full axis-aligned cubes.
        rng=random.Random(SEED+5)
        for _ in range(1000):
            lo=tuple(rng.randrange(-20,20) for _ in range(3))
            hi=tuple(lo[i]+rng.randrange(1,8) for i in range(3))
            eye=tuple(rng.randrange(-30,30) for _ in range(3))
            for d,normal in enumerate(DIRS):
                axis=d//2;positive=d%2==0
                rejected=eye[axis]<=lo[axis] if positive else eye[axis]>=hi[axis]
                if rejected:
                    for plane in range(lo[axis]+1,hi[axis]+1) if positive else range(lo[axis],hi[axis]):
                        dot=(eye[axis]-plane)*(1 if positive else -1)
                        self.assertLessEqual(dot,0)
            COUNTS['direction_range_cases']+=1

    def test_lod_sufficient_aggregate(self):
        rng=random.Random(SEED+6)
        leaves=[rng.randrange(2) for _ in range(512)]
        tree=HistogramTree(leaves)
        for _ in range(1000):
            i=rng.randrange(len(leaves));v=rng.randrange(2)
            old=leaves[i];leaves[i]=v
            changed=tree.edit(i,v)
            expected=HistogramTree(leaves)
            self.assertEqual(tree.levels,expected.levels)
            self.assertEqual(changed,0 if old==v else 4)
            COUNTS['incremental_lod_edits']+=1

    def test_lod_negative_results(self):
        a_counts=[5]*5+[0]*3
        self.assertEqual(sum(a_counts),25)
        self.assertEqual(sum(x>4 for x in a_counts),5)
        # Child display values unchanged, exact root winner changes.
        before=[5]+[4]*7
        after=before.copy();after[1]=3;after[2]=3
        child_winners=lambda counts:[x>4 for x in counts] # ties -> B
        self.assertEqual(child_winners(before),child_winners(after))
        self.assertGreater(sum(before),32)
        self.assertLess(sum(after),32)
        # OR occupancy is NOT a safe replacement for exact opaque occluders.
        block=[1]*8;block[3]=0
        self.assertTrue(any(block));self.assertFalse(all(block))
        COUNTS['lod_counterexamples']=3

    def test_loose_bounds(self):
        rng=random.Random(SEED+7)
        points:set[V]=set();lo=None;hi=None
        for _ in range(2000):
            p=tuple(rng.randrange(-10,11) for _ in range(3))
            if rng.randrange(2):
                points.add(p)
                lo=p if lo is None else tuple(min(lo[i],p[i]) for i in range(3))
                hi=p if hi is None else tuple(max(hi[i],p[i]) for i in range(3))
            else:
                points.discard(p) # no shrink; still conservative
            if points:
                self.assertTrue(all(all(lo[i]<=p[i]<=hi[i] for i in range(3)) for p in points))
            COUNTS['loose_bound_edits']+=1
        # Uniform solid does not imply empty surface.
        n=3;world={p:1 for p in itertools.product(range(n),repeat=3)}
        self.assertEqual(len(face_reference(world)),6*n*n)

    def test_analytic_interval(self):
        rng=random.Random(SEED+8)
        for _ in range(1500):
            ymin=rng.uniform(-100,100);ymax=ymin+rng.uniform(0,100)
            hmin=rng.uniform(-100,100);hmax=hmin+rng.uniform(0,100)
            a=rng.uniform(-10,10)
            lower=ymin-hmax-abs(a);upper=ymax-hmin+abs(a)
            y=rng.uniform(ymin,ymax);h=rng.uniform(hmin,hmax);noise=rng.uniform(-1,1)
            f=y-h+a*noise
            self.assertLessEqual(lower-1e-12,f);self.assertLessEqual(f,upper+1e-12)
            COUNTS['analytic_interval_samples']+=1

    def test_negative_coordinates(self):
        for s in (2,16,32,62):
            for x in range(-513,514):
                q,r=divmod(x,s)
                self.assertEqual(q*s+r,x)
                self.assertTrue(0<=r<s)
                COUNTS['negative_coordinate_cases']+=1
        self.assertNotEqual(int(-1/16),-1//16)

    def test_deterministic_quota(self):
        rng=random.Random(SEED+9)
        edits=[[(rng.randrange(50),rng.randrange(100)) for _ in range(7)] for _ in range(100)]
        def run():
            source=[0]*50;published=[0]*50;pending=DirtyBits(50);trace=[]
            for changes in edits+([[]]*30):
                for i,v in changes:
                    if source[i]!=v:source[i]=v;pending.set(i)
                this=[]
                for _ in range(4):
                    i=pending.pop_next()
                    if i is None:break
                    published[i]=source[i] # complete atomic result, then publish
                    this.append((i,published[i]))
                trace.append(this)
            self.assertEqual(source,published)
            self.assertEqual(pending.members(),set())
            return trace
        self.assertEqual(run(),run())
        # Checking a time budget before a non-preemptible call can overshoot it.
        def time_budgeted(costs,budget):
            used=0;finished=0
            for cost in costs:
                if used>=budget:break
                used+=cost;finished+=1
            return finished,used
        self.assertNotEqual(time_budgeted([1,1,1],2)[0],time_budgeted([3,1,1],2)[0])
        self.assertGreater(time_budgeted([10],2)[1],2)
        COUNTS['deterministic_replay_frames']=130
        COUNTS['time_budget_counterexamples']=2

    def test_failed_build_and_arithmetic(self):
        # Pop is destructive: a failed build MUST restore dirtiness or use peek.
        pending=DirtyBits(4);pending.set(2);published={2: 'old complete mesh'}
        index=pending.pop_next()
        try:
            raise MemoryError('injected output capacity failure')
        except MemoryError:
            pending.set(index)
        self.assertEqual(pending.members(),{2})
        self.assertEqual(published[2],'old complete mesh')
        index=pending.pop_next()
        temporary='new complete mesh'
        published[index]=temporary
        self.assertEqual(pending.members(),set())
        self.assertEqual(published[2],temporary)
        self.assertEqual(math.comb(20,10),184756)
        self.assertAlmostEqual(0.48/0.89,0.5393258426966292)
        self.assertAlmostEqual((0.89-0.48)/0.89,0.4606741573033708)
        COUNTS['failure_recovery_and_arithmetic_checks']=7

    def test_gpu_lifetime_model(self):
        # Logical model only: a slot cannot be reused just because K frames passed.
        slots=[None,None,None]
        def allocate(frame,completed):
            i=frame%len(slots)
            previous=slots[i]
            if previous is not None and previous not in completed:
                return False
            slots[i]=frame
            return True
        self.assertTrue(allocate(0,set()))
        self.assertTrue(allocate(1,set()))
        self.assertTrue(allocate(2,set()))
        self.assertFalse(allocate(3,set()))
        self.assertTrue(allocate(3,{0}))
        COUNTS['gpu_lifetime_model_checks']=5


def main()->int:
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',default='simple_first_results.json')
    args=parser.parse_args()
    suite=unittest.defaultTestLoader.loadTestsFromTestCase(Checks)
    result=unittest.TextTestRunner(verbosity=2).run(suite)
    report={
        'seed':SEED,'test_methods':result.testsRun,'success':result.wasSuccessful(),
        'failures':len(result.failures),'errors':len(result.errors),
        'case_counts':dict(sorted(COUNTS.items())),
        'scope':'Python reference models only. No native engine, GPU, actual threads, shaders, visual seams, disk throughput or frame-time benchmark was executed.',
        'interpretation':'Random/exhaustive finite checks complement the stated invariant proofs. They are not proofs for arbitrary third-party implementations.',
    }
    with open(args.output,'w',encoding='utf-8') as f:json.dump(report,f,ensure_ascii=False,indent=2)
    print(json.dumps(report,ensure_ascii=False,indent=2))
    return 0 if result.wasSuccessful() else 1

if __name__=='__main__':
    raise SystemExit(main())
