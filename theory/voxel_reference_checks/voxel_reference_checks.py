#!/usr/bin/env python3
"""Reference checks for the voxel optimization atlas. Python 3.10+, stdlib only.
Run: python voxel_reference_checks.py --json results.json
This tests restricted opaque-cube algorithms, not a production engine or GPU.
"""
from __future__ import annotations
import argparse
import itertools
import json
import random
from collections import defaultdict

Face = tuple[int, int, int, int, int, int]  # axis, sign, plane, u, v, material

def scalar_faces(a: list[list[list[int]]], n: int) -> set[Face]:
    """Interior is [1,n]^3, with a one-cell arbitrary halo."""
    out: set[Face] = set()
    for z in range(1, n + 1):
        for y in range(1, n + 1):
            for x in range(1, n + 1):
                m = a[z][y][x]
                if not m:
                    continue
                if not a[z][y][x-1]: out.add((0,-1,x-1,y-1,z-1,m))
                if not a[z][y][x+1]: out.add((0, 1,x,  y-1,z-1,m))
                if not a[z][y-1][x]: out.add((1,-1,y-1,x-1,z-1,m))
                if not a[z][y+1][x]: out.add((1, 1,y,  x-1,z-1,m))
                if not a[z-1][y][x]: out.add((2,-1,z-1,x-1,y-1,m))
                if not a[z+1][y][x]: out.add((2, 1,z,  x-1,y-1,m))
    return out

def bit_faces(a: list[list[list[int]]], n: int) -> set[Face]:
    """One uint64 per X line. n<=62 because two bits store the halo."""
    if not 1 <= n <= 62:
        raise ValueError("This implementation requires 1 <= n <= 62")
    words = [[sum(int(bool(a[z][y][x])) << x for x in range(n+2))
              for y in range(n+2)] for z in range(n+2)]
    interior = ((1 << n) - 1) << 1
    out: set[Face] = set()
    for z in range(1, n+1):
        for y in range(1, n+1):
            w = words[z][y]
            masks = (
                (0,-1, w & ~(w << 1)),
                (0, 1, w & ~(w >> 1)),
                (1,-1, w & ~words[z][y-1]),
                (1, 1, w & ~words[z][y+1]),
                (2,-1, w & ~words[z-1][y]),
                (2, 1, w & ~words[z+1][y]),
            )
            for axis, sign, raw in masks:
                bits = raw & interior
                while bits:
                    lowest = bits & -bits
                    x = lowest.bit_length() - 1
                    m = a[z][y][x]
                    if axis == 0: f = (axis,sign,x-(sign<0),y-1,z-1,m)
                    elif axis == 1: f = (axis,sign,y-(sign<0),x-1,z-1,m)
                    else: f = (axis,sign,z-(sign<0),x-1,y-1,m)
                    out.add(f)
                    bits ^= lowest
    return out

def greedy(faces: set[Face]):
    """Simple rectangle partition. Each material is kept separate.
    Returns (axis, sign, plane, u, v, width, height, material).
    Deliberately readable reference code, not a speed benchmark.
    """
    groups = defaultdict(set)
    for axis, sign, plane, u, v, material in faces:
        groups[(axis,sign,plane,material)].add((u,v))
    out = []
    for (axis,sign,plane,material), cells in groups.items():
        while cells:
            u,v = min(cells, key=lambda p:(p[1],p[0]))
            width = 1
            while (u+width,v) in cells: width += 1
            height = 1
            while all((u+dx,v+height) in cells for dx in range(width)):
                height += 1
            for dy in range(height):
                for dx in range(width):
                    cells.remove((u+dx,v+dy))
            out.append((axis,sign,plane,u,v,width,height,material))
    return out

def decode_and_check(quads, reference: set[Face]) -> None:
    decoded = set()
    area = 0
    for axis,sign,plane,u,v,width,height,material in quads:
        assert width > 0 and height > 0
        for dy in range(height):
            for dx in range(width):
                f=(axis,sign,plane,u+dx,v+dy,material)
                assert f not in decoded, "Overlapping faces"
                decoded.add(f)
                area += 1
    assert decoded == reference, "Missing or extra faces"
    assert area == len(reference)

def empty(n):
    return [[[0]*(n+2) for _ in range(n+2)] for _ in range(n+2)]

def check_world(a, n):
    ref = scalar_faces(a,n)
    got = bit_faces(a,n)
    assert ref == got, "Bit mask mismatch"
    qs = greedy(got)
    decode_and_check(qs,ref)
    return len(ref), len(qs)

def multiword_line_faces(bits: list[int], exterior_left=0, exterior_right=0):
    """True 64-bit blocks with explicit carry across word boundaries."""
    width=64
    limit=(1<<width)-1
    words=[]
    for start in range(0,len(bits),width):
        words.append(sum(int(bool(b))<<j for j,b in enumerate(bits[start:start+width])))
    minus=[]; plus=[]
    for k,w in enumerate(words):
        valid=min(width,len(bits)-k*width)
        mask=(1<<valid)-1
        left_bit=((words[k-1]>>63)&1) if k else int(bool(exterior_left))
        left_neighbors=((w<<1)&limit)|left_bit
        if valid < 64:
            right_neighbors=(w>>1)|(int(bool(exterior_right))<<(valid-1))
        else:
            right_bit=(words[k+1]&1) if k+1<len(words) else int(bool(exterior_right))
            right_neighbors=(w>>1)|(right_bit<<63)
        fm=w & ~left_neighbors & mask
        fp=w & ~right_neighbors & mask
        minus.extend(k*width+j for j in range(valid) if (fm>>j)&1)
        plus.extend(k*width+j for j in range(valid) if (fp>>j)&1)
    return set(minus),set(plus)

def packed_max(a,b):
    """Independent SWAR nibble max, with guard bits separating each lane."""
    component=0x0f0f0f0f
    guard=0x20202020
    carry=0x10101010
    def less_half(x,y):
        d=(((x&component)|guard)-(y&component))&carry
        return (d>>1)|(d>>2)|(d>>3)|(d>>4)
    less=less_half(a,b)|(less_half(a>>4,b>>4)<<4)
    return (a^((a^b)&less))&0xffffffff

def scalar_packed_max(a,b):
    return sum(max((a>>(4*i))&15,(b>>(4*i))&15)<<(4*i) for i in range(8))

def run():
    rnd=random.Random(0xC0FFEE)
    report={}
    for values in itertools.product(range(3),repeat=8):
        a=empty(2)
        for value,(z,y,x) in zip(values,itertools.product(range(1,3),repeat=3)):
            a[z][y][x]=value
        check_world(a,2)
    report["exhaustive_2x2x2_three_states"]=3**8

    for _ in range(400):
        n=rnd.randint(1,8)
        # Random halo explicitly exercises opaque neighbors at all chunk boundaries.
        a=[[[rnd.choices([0,1,2,3],[5,2,2,1])[0] for _ in range(n+2)]
            for _ in range(n+2)] for _ in range(n+2)]
        check_world(a,n)
    report["random_worlds_with_halo"]=400

    a=empty(8)
    for z,y,x in itertools.product(range(1,9),repeat=3): a[z][y][x]=1
    assert check_world(a,8)==(6*8**2,6)
    # Making every halo cell solid hides the entire interior.
    a=[[[1]*10 for _ in range(10)] for _ in range(10)]
    assert check_world(a,8)==(0,0)
    a=empty(8)
    for z,y,x in itertools.product(range(1,9),repeat=3):
        a[z][y][x]=(x+y+z)%2
    assert check_world(a,8)==(3*8**3,3*8**3)
    report["canonical_worlds"]=3

    line_cases=0
    for n in [1,2,62,63,64,65,127,128,129,191]:
        for _ in range(100):
            values=[rnd.randrange(2) for _ in range(n)]
            left,right=rnd.randrange(2),rnd.randrange(2)
            expected_minus={i for i,b in enumerate(values) if b and not (values[i-1] if i else left)}
            expected_plus={i for i,b in enumerate(values) if b and not (values[i+1] if i+1<n else right)}
            assert multiword_line_faces(values,left,right)==(expected_minus,expected_plus)
            line_cases+=1
    report["multiword_boundary_lines"]=line_cases

    # Per-lane exhaustive tests with all other lanes adversarial/random.
    for lane in range(8):
        for a0,b0 in itertools.product(range(16),repeat=2):
            a=rnd.getrandbits(32); b=rnd.getrandbits(32)
            lane_mask=15<<(4*lane)
            a=(a&~lane_mask)|(a0<<(4*lane))
            b=(b&~lane_mask)|(b0<<(4*lane))
            assert packed_max(a,b)==scalar_packed_max(a,b)
    for _ in range(10000):
        a,b=rnd.getrandbits(32),rnd.getrandbits(32)
        assert packed_max(a,b)==scalar_packed_max(a,b)
    report["swar_nibble_max_pairs"]=8*256+10000

    # Strict majority, no tie-breaking ambiguity:
    # 5 child groups contain 5 A and 3 B; 3 groups contain 0 A and 8 B.
    # Majority of child-majorities is A, but full majority is B (25 vs 39).
    groups=[[1]*5+[0]*3 for _ in range(5)]+[[0]*8 for _ in range(3)]
    parent_of_modes=int(sum(sum(g)>4 for g in groups)>4)
    global_mode=int(sum(map(sum,groups))>32)
    assert parent_of_modes==1 and global_mode==0
    report["lod_majority_counterexample"]={"A":25,"B":39,"hierarchical_mode":"A","global_mode":"B"}

    # The first shift at which nonnegative integer endpoints coincide:
    # k=bit_length(lo XOR hi), not countLeadingZeros(lo XOR hi).
    for lo in range(256):
        for hi in range(lo,256):
            brute=next(k for k in range(9) if (lo>>k)==(hi>>k))
            assert brute==(lo^hi).bit_length()
    report["pop_interval_pairs"]=256*257//2
    report["pop_clz_counterexample"]={"lo":0,"hi":1,"first_equal_shift":1,"clz32_xor":31}

    report["solid_32"]={"naive_quads":6*32**3,"culled_quads":6*32**2,"greedy_quads":6}
    report["checkerboard_32"]={"exposed_quads":3*32**3,"four_vertices_per_quad":4*3*32**3}
    report["status"]="PASS"
    report["limits"]=[
        "Opaque full cubes; materials do not make a voxel translucent.",
        "Greedy coverage only; arbitrary AO/light interpolation, fluids and partial models are not covered.",
        "No GPU rendering, driver test, production-engine build, performance measurement or visual LOD seam validation.",
        "Multiword tests cover 1D boundary logic; arbitrary 3D layouts still require their own integration tests.",
        "SWAR validates packed component-wise max, not a complete light propagation/removal algorithm."
    ]
    return report

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--json",type=str)
    args=parser.parse_args()
    result=run()
    text=json.dumps(result,ensure_ascii=False,indent=2)
    print(text)
    if args.json:
        with open(args.json,"w",encoding="utf-8") as f: f.write(text+"\n")

if __name__=="__main__":
    main()
