"""Executable reference models, NOT Structura production code or a GPU benchmark.
Run: python test_contracts.py --json results.json
Python 3.10+, standard library only. No sleeps, network, or GPU required.
"""
from __future__ import annotations
import argparse
import collections
import hashlib
import itertools
import json
import math
from pathlib import Path
import platform
import random
import sqlite3
import subprocess
import sys
import tempfile
import unittest

COUNTERS: dict[str, int] = collections.defaultdict(int)
DIRS = ((1,0,0),(-1,0,0),(0,1,0),(0,-1,0),(0,0,1),(0,0,-1))

def surface(cells):
    return {(p, d) for p in cells for d in DIRS
            if tuple(p[i]+d[i] for i in range(3)) not in cells}

def greedy(mask):
    """Deterministic 2D rectangle cover; 0 means absent, integer values are attributes."""
    a = [list(row) for row in mask]
    n, m = len(a), len(a[0])
    out = []
    for y in range(n):
        for x in range(m):
            k = a[y][x]
            if not k:
                continue
            w = 1
            while x+w < m and a[y][x+w] == k:
                w += 1
            h = 1
            while y+h < n and all(a[y+h][u] == k for u in range(x, x+w)):
                h += 1
            for v in range(y,y+h):
                for u in range(x,x+w):
                    a[v][u] = 0
            out.append((x,y,w,h,k))
    return out

def image_pyramid(base):
    a = [list(r) for r in base]
    levels = [a]
    while len(a) > 1:
        n = len(a)//2
        a = [[sum(levels[-1][2*y+v][2*x+u] for u in (0,1) for v in (0,1))
              for x in range(n)] for y in range(n)]
        levels.append(a)
    return levels

def pyramid_edit(levels, x, y, value):
    levels[0][y][x] = value
    for level in range(1,len(levels)):
        x, y = x//2, y//2
        child = levels[level-1]
        levels[level][y][x] = sum(child[2*y+v][2*x+u] for u in (0,1) for v in (0,1))
        COUNTERS['incremental_mip_ancestors'] += 1

class ResourceBroker:
    """No callbacks are allowed to mutate the current view spec."""
    def __init__(self):
        self.views = {}
        self.ready = set()
        self.active = set()
        self.starts = collections.Counter()
    def set_view(self, identity, key):
        self.views[identity] = key
        if key not in self.ready and key not in self.active:
            self.active.add(key)
            self.starts[key] += 1
    def close(self, identity):
        self.views.pop(identity,None)
    def complete(self,key):
        self.active.discard(key)
        self.ready.add(key)
    def shown(self,identity):
        key = self.views.get(identity)
        return key if key in self.ready else None

class Ledger:
    def __init__(self,budget):
        self.budget = budget
        self.live = {}
        self.retired = {}
    @property
    def used(self):
        return sum(self.live.values())+sum(size for size,fence in self.retired.values())
    def admit(self,key,size):
        if size < 0 or key in self.live or key in self.retired:
            raise ValueError('invalid reservation')
        if self.used+size > self.budget:
            return False
        self.live[key]=size
        return True
    def retire(self,key,fence):
        self.retired[key]=(self.live.pop(key),fence)
    def collect(self,completed):
        self.retired={k:v for k,v in self.retired.items() if v[1]>completed}

class Contracts(unittest.TestCase):
    def test_negative_coordinates_roundtrip(self):
        for n in (16,32,64,128):
            for x in range(-2048,2049):
                q,r=divmod(x,n)
                self.assertEqual(q*n+r,x)
                self.assertTrue(0<=r<n)
                COUNTERS['coordinate_cases']+=1

    def test_bit_visibility_exhaustive(self):
        n=16; mask=(1<<n)-1
        for encoded in range(1<<(n+2)):
            center=(encoded>>1)&mask
            pos=center & ~((encoded>>2)&mask) & mask
            neg=center & ~(encoded&mask) & mask
            rp=rn=0
            for i in range(n):
                b=(encoded>>(i+1))&1
                if b and not ((encoded>>(i+2))&1): rp|=1<<i
                if b and not ((encoded>>i)&1): rn|=1<<i
            self.assertEqual((pos,neg),(rp,rn))
            COUNTERS['bitmask_configurations']+=1
        COUNTERS['unit_face_boolean_comparisons']=2*n*(1<<(n+2))

    def test_greedy_is_exact_attribute_partition(self):
        rng=random.Random(771)
        for case in range(180):
            n=1+case%16
            a=[[rng.randrange(5) for x in range(n)] for y in range(n)]
            result={}
            for x,y,w,h,k in greedy(a):
                for v in range(y,y+h):
                    for u in range(x,x+w):
                        self.assertNotIn((u,v),result)
                        result[u,v]=k
            expected={(x,y):a[y][x] for y in range(n) for x in range(n) if a[y][x]}
            self.assertEqual(result,expected)
            COUNTERS['greedy_attribute_masks']+=1

    def test_axis_cut_new_faces_equal_rebuild(self):
        rng=random.Random(438)
        n=5
        allcells=list(itertools.product(range(n),repeat=3))
        inputs=[set(),set(allcells),{p for p in allcells if sum(p)%2}]
        inputs += [{p for p in allcells if rng.random()<rng.choice((.15,.5,.85))} for _ in range(24)]
        for original in inputs:
            oldfaces=surface(original)
            for axis in range(3):
                for k in range(n+1):
                    for side in (-1,1):
                        keep={p for p in original if (p[axis]<k if side==-1 else p[axis]>=k)}
                        added=set()
                        d=tuple((-side if j==axis else 0) for j in range(3))
                        boundary=k-1 if side==-1 else k
                        for p in keep:
                            q=tuple(p[j]+d[j] for j in range(3))
                            if p[axis]==boundary and q in original:
                                added.add((p,d))
                        retained={(p,d) for p,d in oldfaces if p in keep}
                        self.assertEqual(retained|added,surface(keep))
                        COUNTERS['axis_cut_cases']+=1

    def test_3d_mip_does_not_preserve_plane(self):
        a={(x,y,z):int(x==0) for x,y,z in itertools.product((0,1),repeat=3)}
        b={(x,y,z):int(x==1) for x,y,z in itertools.product((0,1),repeat=3)}
        self.assertEqual(sum(a.values()),sum(b.values()))
        self.assertNotEqual([a[0,y,z] for y,z in itertools.product((0,1),repeat=2)],
                            [b[0,y,z] for y,z in itertools.product((0,1),repeat=2)])
        COUNTERS['volume_mip_counterexamples']=1

    def test_inplane_incremental_pyramid(self):
        rng=random.Random(913)
        n=16; a=[[rng.randrange(5) for _ in range(n)] for _ in range(n)]
        levels=image_pyramid(a)
        for i in range(512):
            x,y=rng.randrange(n),rng.randrange(n)
            v=rng.randrange(7)
            a[y][x]=v
            pyramid_edit(levels,x,y,v)
            self.assertEqual(levels,image_pyramid(a))
            COUNTERS['slice_incremental_edits']=i+1

    def test_octree_frontier_coverage(self):
        rng=random.Random(893)
        depth=3
        leaves=list(itertools.product(range(8),repeat=depth))
        frontier={()}
        for step in range(2000):
            refinable=sorted(p for p in frontier if len(p)<depth)
            coarsenable=sorted({p[:-1] for p in frontier if p and all(p[:-1]+(i,) in frontier for i in range(8))})
            if refinable and (not coarsenable or rng.random()<.52):
                p=rng.choice(refinable); frontier.remove(p)
                frontier.update(p+(i,) for i in range(8))
            elif coarsenable:
                p=rng.choice(coarsenable)
                frontier.difference_update(p+(i,) for i in range(8));frontier.add(p)
            for leaf in leaves:
                self.assertEqual(sum(leaf[:len(p)]==p for p in frontier),1)
            COUNTERS['frontier_transitions']+=1

    def test_resource_late_answers_and_singleflight(self):
        keys=[('worldA','top',0,'r1'),('worldA','sliceX',5,'r1'),('worldA','sliceX',6,'r1'),
              ('worldA','top',0,'r2'),('worldB','top',0,'r1'),('worldB','sliceZ',2,'r1')]
        for order in itertools.permutations(keys):
            b=ResourceBroker()
            b.set_view(('main',1),keys[0]);b.set_view(('preview',1),keys[0])
            self.assertEqual(b.starts[keys[0]],1)
            for key in keys[1:]:b.set_view(('main',1),key)
            b.close(('preview',1));b.set_view(('preview',2),keys[4])
            for key in order:
                b.complete(key)
                self.assertEqual(b.views[('main',1)],keys[-1])
                self.assertIn(b.shown(('main',1)),(None,keys[-1]))
                self.assertIn(b.shown(('preview',2)),(None,keys[4]))
                self.assertNotIn(('preview',1),b.views)
            COUNTERS['arrival_permutations']+=1

    def test_memory_peak_and_fence_retirement(self):
        x=Ledger(100)
        self.assertTrue(x.admit('parent',60))
        self.assertFalse(x.admit('children',50))
        self.assertTrue(x.admit('children',40))
        self.assertEqual(x.used,100)
        x.retire('parent',7)
        self.assertEqual(x.used,100)
        self.assertFalse(x.admit('new',1))
        x.collect(6);self.assertEqual(x.used,100)
        x.collect(7);self.assertEqual(x.used,40)
        self.assertTrue(x.admit('new',60))
        COUNTERS['memory_contract_scenarios']=1

    def test_projection_bound(self):
        rng=random.Random(876)
        for _ in range(20000):
            e=10**rng.uniform(-5,2)
            z=e+rng.uniform(.01,10000)
            x=rng.uniform(-3,3)*z
            dx,dz=rng.uniform(-e,e),rng.uniform(-e,e)
            f=rng.uniform(100,3000)
            actual=abs(f*(x+dx)/(z+dz)-f*x/z)
            bound=f*e*(1+abs(x)/z)/(z-e)
            self.assertLessEqual(actual,bound+1e-7*max(1,bound))
            COUNTERS['projection_samples']+=1

    def test_three_way_rebase(self):
        conflict=object()
        def merge(base,local,remote):
            if local==base:return remote
            if remote==base or local==remote:return local
            return conflict
        for base,local,remote in itertools.product(range(3),repeat=3):
            result=merge(base,local,remote)
            if local!=base and remote!=base and local!=remote:
                self.assertIs(result,conflict)
            else:
                self.assertIn(result,(local,remote))
                if local==base:self.assertEqual(result,remote)
                if remote==base:self.assertEqual(result,local)
            COUNTERS['scalar_rebase_cases']+=1

    def test_sqlite_pointer_atomicity_on_process_exit(self):
        with tempfile.TemporaryDirectory() as tmp:
            db=Path(tmp)/'cache.sqlite'
            c=sqlite3.connect(db)
            c.execute('PRAGMA journal_mode=WAL');c.execute('PRAGMA synchronous=FULL')
            c.executescript('CREATE TABLE payload(id INTEGER PRIMARY KEY, data TEXT);'
                            'CREATE TABLE current(id INTEGER);'
                            "INSERT INTO payload VALUES(0,'old'); INSERT INTO current VALUES(0);")
            c.commit();c.close()
            child='''import sqlite3,sys,os
c=sqlite3.connect(sys.argv[1]);c.execute('PRAGMA synchronous=FULL')
c.execute('BEGIN IMMEDIATE')
c.execute("INSERT INTO payload VALUES(1,'new')")
c.execute('UPDATE current SET id=1')
if sys.argv[2]=='commit': c.commit()
os._exit(23)
'''
            r=subprocess.run([sys.executable,'-c',child,str(db),'rollback'],check=False)
            self.assertEqual(r.returncode,23)
            with sqlite3.connect(db) as c:
                self.assertEqual(c.execute('SELECT id FROM current').fetchone()[0],0)
                self.assertEqual(c.execute('SELECT count(*) FROM payload').fetchone()[0],1)
            r=subprocess.run([sys.executable,'-c',child,str(db),'commit'],check=False)
            self.assertEqual(r.returncode,23)
            with sqlite3.connect(db) as c:
                self.assertEqual(c.execute('SELECT data FROM payload JOIN current USING(id)').fetchone()[0],'new')
                self.assertEqual(c.execute('PRAGMA integrity_check').fetchone()[0],'ok')
            COUNTERS['sqlite_abrupt_process_exits']=2

def main():
    parser=argparse.ArgumentParser();parser.add_argument('--json',default='results.json')
    args=parser.parse_args()
    suite=unittest.defaultTestLoader.loadTestsFromTestCase(Contracts)
    result=unittest.TextTestRunner(verbosity=2).run(suite)
    summary={'suite':'reference-models-v2','tests_run':result.testsRun,'failures':len(result.failures),
             'errors':len(result.errors),'success':result.wasSuccessful(),
             'counters':dict(sorted(COUNTERS.items())),
             'python':sys.version.split()[0],'platform':platform.system(),
             'sqlite':sqlite3.sqlite_version,
             'code_sha256':hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
             'scope':'Small stdlib reference models only; no Structura integration, no GPU benchmark, no power-failure simulation.',
             'not_tested':['lossy LOD geometric seams','VTK','driver timing','power loss or torn writes',
                           'arbitrary block models','full source save recovery','full scheduler liveness']}
    Path(args.json).write_text(json.dumps(summary,ensure_ascii=False,indent=2)+'\n')
    raise SystemExit(not result.wasSuccessful())

if __name__=='__main__':main()
