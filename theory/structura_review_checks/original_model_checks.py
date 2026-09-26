"""Model checks for the Structura architecture review; NOT engine/GPU tests.
Run with Python 3.10+. Uses only the standard library; no timing assertions.
"""
from collections import Counter
from itertools import product, permutations
from math import prod
import json
import random

RNG = random.Random(20260917)
RESULTS = {}


def faces(world):
    """Exact oriented unit faces of opaque full cubes; absent cells are air."""
    result = set()
    for p, material in world.items():
        if not material:
            continue
        for axis in range(3):
            for sign in (-1, 1):
                q = list(p)
                q[axis] += sign
                if not world.get(tuple(q), 0):
                    result.add((p, axis, sign, material))
    return result


def greedy_expand(unit_faces):
    """Merge 2D face masks and expand again; detect overlaps explicitly."""
    planes = {}
    for p, axis, sign, material in unit_faces:
        uv = tuple(p[j] for j in range(3) if j != axis)
        planes.setdefault((axis, sign, p[axis]), {})[uv] = material
    expanded = set()
    quads = 0
    for (axis, sign, plane), mask in planes.items():
        while mask:
            u, v = min(mask)
            material = mask[u, v]
            width = 1
            while mask.get((u + width, v)) == material:
                width += 1
            height = 1
            while all(mask.get((u + x, v + height)) == material
                      for x in range(width)):
                height += 1
            for x in range(width):
                for y in range(height):
                    uv = (u + x, v + y)
                    assert mask.pop(uv) == material
                    p, k = [], 0
                    for j in range(3):
                        if j == axis:
                            p.append(plane)
                        else:
                            p.append(uv[k])
                            k += 1
                    face = (tuple(p), axis, sign, material)
                    assert face not in expanded
                    expanded.add(face)
            quads += 1
    return expanded, quads


def check_bit_masks():
    width = 16
    interior = ((1 << width) - 1) << 1
    for word in range(1 << (width + 2)):
        expected_plus = expected_minus = 0
        for j in range(1, width + 1):
            if (word >> j) & 1:
                if not ((word >> (j + 1)) & 1):
                    expected_plus |= 1 << j
                if not ((word >> (j - 1)) & 1):
                    expected_minus |= 1 << j
        assert word & ~(word >> 1) & interior == expected_plus
        assert word & ~(word << 1) & interior == expected_minus
    RESULTS['bit_masks'] = {'patterns': 1 << 18,
                            'scalar_face_decisions': (1 << 18) * 32}


def check_greedy():
    coords = list(product(range(2), repeat=3))
    count = 0
    for values in product(range(3), repeat=8):
        world = dict(zip(coords, values))
        expected = faces(world)
        actual, _ = greedy_expand(expected)
        assert actual == expected
        count += 1
    for _ in range(200):
        world = {p: RNG.randrange(4) for p in product(range(5), repeat=3)}
        expected = faces(world)
        assert greedy_expand(expected)[0] == expected
    cases = {}
    for n in (4, 8, 16):
        solid = {p: 1 for p in product(range(n), repeat=3)}
        checker = {p: 1 for p in solid if sum(p) % 2 == 0}
        sf, cf = faces(solid), faces(checker)
        assert len(sf) == 6 * n * n
        assert greedy_expand(sf)[1] == 6
        assert len(cf) == 3 * n**3
        assert greedy_expand(cf)[1] == len(cf)
        cases[str(n)] = {'solid_faces': len(sf), 'checker_faces': len(cf)}
    RESULTS['greedy'] = {'exhaustive_2cube_3states': count,
                          'random_5cube': 200, 'canonical': cases}


def check_caps():
    count = 0
    for _ in range(40):
        n = 5
        world = {p: RNG.randrange(3) for p in product(range(n), repeat=3)}
        original = faces(world)
        for axis in range(3):
            for k in range(1, n):
                truncated = {p: m for p, m in world.items() if p[axis] < k}
                retained = {f for f in original if f[0][axis] < k}
                added = set()
                for p, material in world.items():
                    if p[axis] != k - 1 or not material:
                        continue
                    q = list(p)
                    q[axis] += 1
                    if world.get(tuple(q), 0):
                        added.add((p, axis, 1, material))
                assert retained.isdisjoint(added)
                assert retained | added == faces(truncated)
                count += 1
    RESULTS['integer_axis_caps'] = count


def descendants(node, depth=3):
    if len(node) == depth:
        return {node}
    return set().union(*(descendants(node + (i,), depth) for i in range(8)))


def ready_cut(node, target_depth, resident):
    if len(node) < target_depth:
        parts = [ready_cut(node + (i,), target_depth, resident) for i in range(8)]
        if all(part is not None for part in parts):
            return set().union(*parts)
    return {node} if node in resident else None


def check_coverage():
    nodes = [n for d in range(4) for n in product(range(8), repeat=d)]
    leaf_sets = {n: descendants(n) for n in nodes}
    leaves = leaf_sets[()]
    for _ in range(2000):
        resident = {n for n in nodes if RNG.randrange(3) == 0} | {()}
        cut = ready_cut((), RNG.randrange(4), resident)
        coverage = Counter(leaf for n in cut for leaf in leaf_sets[n])
        assert set(coverage) == leaves
        assert set(coverage.values()) == {1}
        assert cut <= resident
    # Fine payloads can replace a parent without intermediate payloads.
    depth2 = set(product(range(8), repeat=2))
    assert ready_cut((), 2, depth2 | {()}) == depth2
    RESULTS['ready_tree_cuts'] = {'random_states': 2000, 'leaves': 512,
                                  'skip_intermediate_payloads': True}


def check_window_shift():
    count = 0
    for n in range(1, 6):
        old = set(product(range(n), repeat=3))
        for delta in product(range(-6, 7), repeat=3):
            new = {tuple(p[j] + delta[j] for j in range(3)) for p in old}
            formula = n**3 - prod(max(0, n - abs(x)) for x in delta)
            assert len(new - old) == formula
            count += 1
    RESULTS['window_shifts'] = count


def check_result_order():
    events = [('view', x) for x in 'ABC'] + [('load', x) for x in 'ABC']
    count = 0
    for order in permutations(events):
        if [x for kind, x in order if kind == 'view'] != list('ABC'):
            continue
        current, cache = None, set()
        for kind, x in order:
            if kind == 'view':
                current = x
            else:
                before = current
                cache.add(('document-1', x))
                assert current == before
            visible = {k for k in cache if k == ('document-1', current)}
            assert visible <= {('document-1', current)}
        assert current == 'C' and ('document-1', 'C') in cache
        # A late resource for an old view is reusable, but an old document is not.
        current = 'A'
        assert ('document-1', current) in cache
        assert ('document-2', current) not in cache
        count += 1
    RESULTS['resource_completion_orders'] = count


def check_palette_mapping():
    for _ in range(1000):
        size = RNG.randrange(1, 25)
        palette = [RNG.randrange(50) for _ in range(size)]
        indices = [RNG.randrange(size) for _ in range(4096)]
        mapping = {k: RNG.randrange(12) for k in range(50)}
        changed_palette = [mapping[m] for m in palette]
        assert [changed_palette[i] for i in indices] == [mapping[palette[i]] for i in indices]
    RESULTS['palette_mapping_4096_cells'] = 1000


def check_incremental_sum():
    n = 512
    data = [RNG.randrange(5) for _ in range(n)]
    def full(values):
        levels = [values[:]]
        while len(levels[-1]) > 1:
            old = levels[-1]
            levels.append([sum(old[j:j+8]) for j in range(0, len(old), 8)])
        return levels
    levels = full(data)
    for _ in range(400):
        dirty = {RNG.randrange(n) for _ in range(RNG.randrange(1, 30))}
        for i in dirty:
            data[i] = levels[0][i] = RNG.randrange(5)
        for level in range(1, len(levels)):
            dirty = {i // 8 for i in dirty}
            for i in dirty:
                levels[level][i] = sum(levels[level - 1][8*i:8*i+8])
        assert levels == full(data)
    RESULTS['incremental_associative_rebuilds'] = 400


def check_counterexamples():
    def winner(values):
        c = Counter(values)
        k = min(c, key=lambda x: (-c[x], x))
        return k, c[k], len(values)
    groups = ['AAAAABBB'] * 5 + ['BBBBBBBB'] * 3
    assert winner(''.join(groups))[0] == 'B'
    assert winner([winner(g)[0] for g in groups])[0] == 'A'
    # Even winner + winning count + total is not sufficient for exact mode.
    first = ['AAAAABBB', 'BBBCCCDD']
    second = ['AAAAACCC', 'BBBCCCDD']
    assert list(map(winner, first)) == list(map(winner, second))
    assert winner(''.join(first))[0] != winner(''.join(second))[0]
    # Permuting normal-axis layers does not alter a 3D mean, but alters the slice.
    a = [[[0, 0], [0, 0]], [[1, 1], [1, 1]]]
    b = list(reversed(a))
    assert sum(sum(row) for layer in a for row in layer) == sum(sum(row) for layer in b for row in layer)
    assert a[0] != b[0]
    assert all(-1 // (1 << level) == -1 and 0 // (1 << level) == 0 for level in range(64))
    # Final fit does not imply transition fit.
    budget, parent, children = 10, 6, 8
    assert children <= budget and parent + children > budget
    RESULTS['counterexamples'] = ['majority_of_majorities', 'winner_weight_insufficient',
        '3d_mip_loses_normal', 'zero_anchored_forest', 'transition_memory_deadlock']


def axis_pyramid_samples(dimensions, first_level=1):
    total = 0
    for axis, normal in enumerate(dimensions):
        a, b = [dimensions[j] for j in range(3) if j != axis]
        level = 1
        while max(a, b) > 1:
            a, b = (a + 1) // 2, (b + 1) // 2
            if level >= first_level:
                total += normal * a * b
            level += 1
    return total


def check_arithmetic():
    assert axis_pyramid_samples((64, 1, 1)) == 126
    rows = []
    for length in (1024, 4096, 16384):
        n = length * length * 384
        rows.append(dict(length=length, chunks=(length//16)**2,
            sections=(length//16)**2*24, dense_u16_GiB=n*2/2**30,
            dense_u32_GiB=n*4/2**30, map_RGBA8_mips_MiB=length**2*4*4/3/2**20))
    RESULTS['resource_models'] = rows
    RESULTS['axis_pyramid_4096x384x4096_8bytes_GiB'] = {
        str(k): axis_pyramid_samples((4096, 384, 4096), k)*8/2**30
        for k in (1, 2, 3)}


def main():
    for fn in (check_bit_masks, check_greedy, check_caps, check_coverage,
               check_window_shift, check_result_order, check_palette_mapping,
               check_incremental_sum, check_counterexamples, check_arithmetic):
        fn()
    print(json.dumps({'status': 'PASS', 'seed': 20260917, 'results': RESULTS},
                     ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()