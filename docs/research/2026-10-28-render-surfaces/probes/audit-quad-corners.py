import hashlib
import itertools
import json
from pathlib import Path
import sys


repository = Path(sys.argv[1]).resolve()
output = Path(sys.argv[2])
patterns = list(itertools.product(range(4), repeat=4))
rows = []
for back in (False, True):
    ambient = diagonal = 0
    for levels in patterns:
        cpu = [3, 2, 1, 0] if back else [0, 1, 2, 3]
        shift = int(levels[0] + levels[2] < levels[1] + levels[3])
        gpu = [(index + shift) % 4 for index in ([0, 3, 2, 1] if back else [0, 1, 2, 3])]
        ambient += any(levels[index] != levels[cpu[index]] for index in range(4))
        diagonal += set(cpu[::2]) != set(gpu[::2])
    rows.append({
        "back_face": back,
        "ao_patterns": len(patterns),
        "corner_light_permutations_disagree": ambient,
        "triangle_diagonal_disagrees": diagonal,
        "cpu_single_sided": False,
        "world_culls_back": True,
    })
names = ["Modules/Engine/Meshing/Sources/SurfaceMesh.swift", "Modules/Engine/Rendering/Sources/Terrain.metal"]
sources = {name: (repository / name).read_text() for name in names}
cpu = sources[names[0]]
metal = sources[names[1]]
report = {
    "method": "Exhaustive evaluation of the recorded corner formulas, not execution of Swift/Metal. Re-audit formulas when source changes.",
    "files": {name: hashlib.sha256((repository / name).read_bytes()).hexdigest() for name in names},
    "recorded_cpu": cpu[cpu.index("    package static func unpack(_ quad:"):cpu.index("    package static func unpack(_ object:")],
    "recorded_metal": metal[metal.index("vertex RasterVertex terrainVertex"):metal.index("bool previewReplaces")],
    "per_face": rows,
    "example": {"ambient_levels": [0, 3, 0, 0], "factor_at_face_center_cpu": 1, "factor_at_face_center_gpu": 0.7},
}
output.write_text(json.dumps(report, indent=2) + "\n")
print(json.dumps(rows))
