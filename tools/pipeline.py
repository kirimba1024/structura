#!/usr/bin/env python3
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from datetime import date
from pathlib import Path
from typing import Optional

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from tools.prepare_build import prepare as prepare_build  # noqa: E402

PY = sys.executable
BUILD = ROOT / "build"
DEBUG = BUILD / "debug"
BUILD_RENDERS = BUILD / "renders"
STRUCTURE_OUT = BUILD / "data" / "structura" / "structure"

os.environ.setdefault("MPLCONFIGDIR", "/tmp/structura-matplotlib")
os.environ.setdefault("XDG_CACHE_HOME", "/tmp/structura-cache")
if "STRUCTURA_MINECRAFT_ASSETS" not in os.environ:
    default_jar = (
        Path.home() / "Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar"
    )
    if default_jar.is_file():
        os.environ["STRUCTURA_MINECRAFT_ASSETS"] = str(default_jar)


def run(module: str, *args) -> None:
    subprocess.run([PY, "-m", module, *[str(a) for a in args]], check=True, cwd=ROOT)


def run_script(relative_path: str, *args) -> None:
    subprocess.run(
        [PY, str(ROOT / relative_path), *[str(a) for a in args]], check=True, cwd=ROOT,
    )


def run_capture(module: str, *args) -> str:
    result = subprocess.run(
        [PY, "-m", module, *[str(a) for a in args]],
        check=True, cwd=ROOT, capture_output=True, text=True,
    )
    return result.stdout


def slugify(name: str) -> str:
    stripped = name.replace("[", "").replace("]", "")
    replaced = re.sub(r"[^A-Za-z0-9]", "_", stripped)
    return re.sub(r"_+", "_", replaced.lower()).strip("_")


def salt_for(name: str) -> int:
    result = subprocess.run(["cksum"], input=name.encode(), capture_output=True, check=True)
    return 10000000 + int(result.stdout.split()[0]) % 900000000


def house_loot(src: Path, name: str) -> None:
    snow_stripped = DEBUG / f"{name}_snow_stripped.nbt"
    run("structura_geo.strip_snow_layer", src, snow_stripped)
    chests = DEBUG / f"{name}_chests.nbt"
    run("tools.datapack.chest_loot", snow_stripped, chests)
    run("tools.datapack.default_loot", chests, DEBUG / f"{name}_loot.nbt")


def house_deploy(variant: str, salt: int, start_height, heightmap: str, biomes: str) -> None:
    run("tools.datapack.biome_tags")
    run("tools.datapack.processor_list", "structura:aged_stone")
    run(
        "tools.datapack.house_pool", f"structura:{variant}", f"structura:{variant}_pool",
        "--processors", "structura:aged_stone",
    )
    run(
        "tools.datapack.worldgen", f"structura:{variant}_structure", f"structura:{variant}_pool",
        "--spacing", 34, "--separation", 8, "--salt", salt, "--start-height", start_height,
        "--heightmap", heightmap, "--biomes", biomes,
    )


def house_render(final_nbt: Path, label: str, envelope_masks: Path, pod_masks: Path) -> None:
    run(
        "structura_render.projections", final_nbt, BUILD_RENDERS / f"{label}_projections.png",
        "--envelope-masks", envelope_masks, "--pod-masks", pod_masks,
    )


def publish_structure(variant: str, final_nbt: Path) -> None:
    deployed = STRUCTURE_OUT / f"{variant}.nbt"
    deployed.parent.mkdir(parents=True, exist_ok=True)
    deployed.write_bytes(final_nbt.read_bytes())


def house_deploy_and_render_flush(
    variant: str, display: str, salt: int, start_height, heightmap: str, biomes: str,
) -> None:
    final_nbt = DEBUG / f"{variant}_final.nbt"
    publish_structure(variant, final_nbt)
    house_deploy(variant, salt, start_height, heightmap, biomes)
    run(
        "structura_render.projections", final_nbt, BUILD_RENDERS / f"{display}_projections.png",
        "--envelope-masks", DEBUG / f"{variant}_envelope.npz",
    )


USE_DROPLET = True

DROPLET_COMMON = (
    "--droplet", "--droplet-spread", 0.8,
)

TERRAIN_POD_COMMON = (
    "--top-radius", 2, "--bulge", 4, "--curve-amount", 11, "--curve-angle", 25,
    "--curve-twist", 65, "--rounding", 4.0, "--roundness", 0.2, "--smoothing", 2.2,
    "--geoid-amount", 10, "--geoid-cell", 10, "--pit-count", 5,
    "--pit-min-radius", 2, "--pit-max-radius", 4, "--wrap-radius", 3.0, "--wrap-smoothing", 2.0,
    "--wrap-taper", 0.15,
    "--repose-angle", 37, "--repose-toe-angle", 27, "--repose-concavity", 12,
)


def house_variant_terrain(
    name: str, display: str, salt: int, max_depth: int, base_y: Optional[int] = None,
) -> None:
    variant = name
    enveloped = DEBUG / f"{variant}_enveloped.nbt"
    envelope_masks = DEBUG / f"{variant}_envelope.npz"
    final_nbt = DEBUG / f"{variant}_final.nbt"
    pod_masks = DEBUG / f"{variant}_pod.npz"
    summary_json = DEBUG / f"{variant}_pod_summary.json"
    base_y_args = ("--base-y", base_y) if base_y is not None else ()
    run(
        "structura_geo.envelope", DEBUG / f"{name}_loot.nbt", enveloped,
        "--aura-radius", 0, "--cavern-aura-radius", 0, "--masks", envelope_masks,
        *base_y_args,
    )
    run(
        "structura_geo.terrain_pod", enveloped, final_nbt,
        "--envelope-masks", envelope_masks, "--masks", pod_masks,
        "--max-depth", max_depth,
        *(DROPLET_COMMON if USE_DROPLET else TERRAIN_POD_COMMON),
        "--summary-json", summary_json,
    )
    summary = json.loads(summary_json.read_text())
    start_height = summary["start_height"]
    print(
        f"body {summary['body_rows']} rows, {summary['pod']} blocks "
        f"-> start-height={start_height} (ground level = y 0)"
    )
    publish_structure(variant, final_nbt)
    house_deploy(variant, salt, start_height, "WORLD_SURFACE_WG", "#structura:surface_land")
    house_render(final_nbt, display, envelope_masks, pod_masks)


def house_variant_sky(
    name: str, display: str, salt: int, max_depth: int, base_y: Optional[int] = None,
) -> None:
    variant = f"{name}_sky"
    enveloped = DEBUG / f"{variant}_enveloped.nbt"
    envelope_masks = DEBUG / f"{variant}_envelope.npz"
    final_nbt = DEBUG / f"{variant}_final.nbt"
    pod_masks = DEBUG / f"{variant}_pod.npz"
    base_y_args = ("--base-y", base_y) if base_y is not None else ()
    run(
        "structura_geo.envelope", DEBUG / f"{name}_loot.nbt", enveloped,
        "--aura-radius", 0, "--cavern-aura-radius", 0, "--masks", envelope_masks,
        *base_y_args,
    )
    run(
        "structura_geo.terrain_pod", enveloped, final_nbt,
        "--envelope-masks", envelope_masks, "--masks", pod_masks,
        "--max-depth", max_depth, *(DROPLET_COMMON if USE_DROPLET else TERRAIN_POD_COMMON),
        "--vine-density", 0.12, "--vine-length", 4,
    )
    publish_structure(variant, final_nbt)
    house_deploy(variant, salt, 170, "none", "#structura:sky_anywhere")
    house_render(final_nbt, f"{display}_sky", envelope_masks, pod_masks)


def house_variant_underwater(
    name: str, display: str, salt: int, max_depth: int, base_y: Optional[int] = None,
) -> None:
    variant = f"{name}_underwater"
    enveloped = DEBUG / f"{variant}_enveloped.nbt"
    envelope_masks = DEBUG / f"{variant}_envelope.npz"
    pre_port = DEBUG / f"{variant}_pre_port.nbt"
    pad_masks = DEBUG / f"{variant}_pad.npz"
    final_nbt = DEBUG / f"{variant}_final.nbt"
    base_y_args = ("--base-y", base_y) if base_y is not None else ()
    run(
        "structura_geo.envelope", DEBUG / f"{name}_loot.nbt", enveloped,
        "--aura-radius", 0, "--cavern-aura-radius", 0,
        "--glass-dome", "--glass-layers", 1, "--masks", envelope_masks,
        *base_y_args,
    )
    run(
        "structura_geo.terrain_pod", enveloped, pre_port,
        "--envelope-masks", envelope_masks, "--masks", pad_masks,
        "--max-depth", max_depth,
        *(DROPLET_COMMON if USE_DROPLET else TERRAIN_POD_COMMON),
        "--outer-grass", "minecraft:sand", "--outer-grass", "minecraft:sand",
        "--outer-grass", "minecraft:sand", "--outer-grass", "minecraft:sand",
        "--outer-grass", "minecraft:sand", "--outer-grass", "minecraft:gravel",
        "--outer-grass", "minecraft:clay",
        "--outer-dirt", "minecraft:sandstone",
    )
    run(
        "structura_geo.dome_doors", pre_port, final_nbt,
        "--pod-masks", pad_masks, "--envelope-masks", envelope_masks,
        "--top-hatch",
    )
    publish_structure(variant, final_nbt)
    house_deploy(variant, salt, -3, "OCEAN_FLOOR_WG", "#structura:ocean")
    house_render(final_nbt, f"{display}_underwater", envelope_masks, pad_masks)


def house_variant_cave(
    name: str, display: str, max_depth: int, base_y: Optional[int] = None,
) -> None:
    variant = f"{name}_cave"
    enveloped = DEBUG / f"{variant}_enveloped.nbt"
    envelope_masks = DEBUG / f"{variant}_envelope.npz"
    final_nbt = DEBUG / f"{variant}_final.nbt"
    pod_masks = DEBUG / f"{variant}_pod.npz"
    base_y_args = ("--base-y", base_y) if base_y is not None else ()
    run(
        "structura_geo.envelope", DEBUG / f"{name}_loot.nbt", enveloped,
        "--aura-radius", 1.0, "--aura-interior-reach", 2.0, "--masks", envelope_masks,
        *base_y_args,
    )
    run(
        "structura_geo.terrain_pod", enveloped, final_nbt,
        "--envelope-masks", envelope_masks, "--masks", pod_masks,
        "--max-depth", max_depth, "--soil-depth", 0, *(DROPLET_COMMON if USE_DROPLET else TERRAIN_POD_COMMON),
        "--grass", "minecraft:stone",
    )
    publish_structure(variant, final_nbt)
    house_render(final_nbt, f"{display}_cave", envelope_masks, pod_masks)


def _flush_variant(
    name: str, display: str, salt: int, start_height, heightmap: str, biomes: str,
    aura_radius: float = 0, base_y: Optional[int] = None,
) -> None:
    variant = name
    final_nbt = DEBUG / f"{variant}_final.nbt"
    args = ["--masks", DEBUG / f"{variant}_envelope.npz"]
    if aura_radius == 0:
        args = ["--aura-radius", 0, "--cavern-aura-radius", 0, *args]
    else:
        args = ["--aura-radius", aura_radius, *args]
    if base_y is not None:
        args = ["--base-y", base_y, *args]
    run("structura_geo.envelope", DEBUG / f"{name}_loot.nbt", final_nbt, *args)
    house_deploy_and_render_flush(variant, display, salt, start_height, heightmap, biomes)


def house_variant_ground(
    name: str, display: str, salt: int, base_y: Optional[int] = None,
) -> None:
    _flush_variant(
        name, display, salt, 0, "WORLD_SURFACE_WG", "#structura:surface_land", base_y=base_y,
    )


def house_variant_water(
    name: str, display: str, salt: int, base_y: Optional[int] = None,
) -> None:
    _flush_variant(
        name, display, salt, 0, "WORLD_SURFACE_WG", "#structura:ocean", base_y=base_y,
    )


def house_variant_seabed(
    name: str, display: str, salt: int, base_y: Optional[int] = None,
) -> None:
    _flush_variant(
        name, display, salt, 0, "OCEAN_FLOOR_WG", "#structura:ocean", base_y=base_y,
    )


def house_variant_underground(
    name: str, display: str, salt: int, start_height=-20, base_y: Optional[int] = None,
) -> None:
    _flush_variant(
        name, display, salt, start_height, "none", "#structura:surface_land",
        aura_radius=1.0, base_y=base_y,
    )


def house_variant_nether(
    name: str, display: str, salt: int, start_height=64, base_y: Optional[int] = None,
) -> None:
    _flush_variant(
        name, display, salt, start_height, "none", "#structura:nether", base_y=base_y,
    )


def review_hints(nbt: Path) -> str:
    from structura_core.aesthetics import flags, report, review_score
    try:
        from structura_render.block_colours import colour_table
        from structura_core import Structure
        colors = colour_table(Structure(nbt).palette) or None
    except Exception:
        colors = None
    data = report(nbt, colors)
    raised = flags(data)
    if not raised:
        return "review hints        : none"
    lines = [f"review hints        : {len(raised)}, weight {review_score(data)} "
             "(what to look at first, never a rejection)"]
    lines += [f"  - {hint}" for hint in raised]
    return "\n".join(lines)


def house_metrics(name: str, dir_: Path) -> None:
    nbt = DEBUG / f"{name}_loot.nbt"
    text = run_capture("structura_core.analyze", nbt)
    geometry = []
    for suffix, label, pod_suffix in (
        ("", "terrain", "pod"), ("_sky", "sky", "pod"),
        ("_underwater", "underwater", "pad"), ("_cave", "cave", "pod"),
    ):
        variant = f"{name}{suffix}"
        masks = DEBUG / f"{variant}_{pod_suffix}.npz"
        envelope = DEBUG / f"{variant}_envelope.npz"
        if not masks.exists() or not envelope.exists():
            continue
        args = [
            masks, "--source", nbt, "--envelope-masks", envelope, "--geometry-only",
        ]
        if label == "underwater":
            args += [
                "--before", DEBUG / f"{variant}_pre_port.nbt",
                "--final", DEBUG / f"{variant}_final.nbt",
            ]
        line = run_capture("structura_geo.placement_report", *args).strip()
        geometry.append(f"geo {label:10s}: {line.removeprefix('geometry ')}")
    report = f"{text.rstrip()}\n{review_hints(nbt)}"
    if geometry:
        report += "\n" + "\n".join(geometry)
    (dir_ / "metrics.txt").write_text(report + "\n")


def _ground_y(masks_path: Path):
    if not masks_path.exists():
        return None
    masks = np.load(masks_path)
    return float(masks["base_y"]) if "base_y" in masks else None


def _run_usdz(src_nbt: Path, out_usdz: Path, ground_y) -> None:
    extra = ["--ground-y", ground_y] if ground_y is not None else []
    run("structura_render.usdz", src_nbt, out_usdz, *extra)


def house_terrain_height_render(name: str, dir_: Path) -> None:
    run(
        "structura_geo.terrain_height_render", DEBUG / f"{name}_loot.nbt",
        "--out-dir", dir_, "--name", "original", "--allow-skip",
    )


def house_finish_showcase(name: str, display: str, dir_: Path) -> None:
    dir_.mkdir(parents=True, exist_ok=True)
    house_metrics(name, dir_)
    run(
        "structura_render.projections", DEBUG / f"{name}_loot.nbt",
        dir_ / "original_projections.png",
    )
    house_terrain_height_render(name, dir_)
    _run_usdz(DEBUG / f"{name}_loot.nbt", dir_ / f"{display}.usdz", None)


def house_finish_single(name: str, display: str, dir_: Path, label: str = "Variant") -> None:
    slug = label.lower()
    dir_.mkdir(parents=True, exist_ok=True)
    house_metrics(name, dir_)
    run(
        "structura_render.projections", DEBUG / f"{name}_loot.nbt",
        dir_ / "original_projections.png",
    )
    house_terrain_height_render(name, dir_)
    (dir_ / f"{slug}_projections.png").write_bytes(
        (BUILD_RENDERS / f"{display}_projections.png").read_bytes()
    )
    ground_y = _ground_y(DEBUG / f"{name}_envelope.npz")
    original_usdz = DEBUG / f"{display}_original.usdz"
    variant_usdz = DEBUG / f"{display}_variant.usdz"
    _run_usdz(DEBUG / f"{name}_loot.nbt", original_usdz, ground_y)
    _run_usdz(STRUCTURE_OUT / f"{name}.nbt", variant_usdz, None)
    run(
        "structura_render.usdz_variants", dir_ / f"{display}.usdz",
        f"Original={original_usdz}", f"{label}={variant_usdz}",
    )


def house_finish(name: str, display: str, dir_: Path) -> None:
    dir_.mkdir(parents=True, exist_ok=True)
    house_metrics(name, dir_)
    run(
        "structura_render.projections", DEBUG / f"{name}_loot.nbt",
        dir_ / "original_projections.png",
    )
    house_terrain_height_render(name, dir_)
    for suffix, label in (("", "terrain"), ("_sky", "sky"), ("_underwater", "underwater"), ("_cave", "cave")):
        (dir_ / f"{label}_projections.png").write_bytes(
            (BUILD_RENDERS / f"{display}{suffix}_projections.png").read_bytes()
        )
    original_ground_y = _ground_y(DEBUG / f"{name}_envelope.npz")
    usdz_by_label = {"Original": DEBUG / f"{display}_original.usdz"}
    _run_usdz(DEBUG / f"{name}_loot.nbt", usdz_by_label["Original"], original_ground_y)
    for suffix, label in (("", "Surface"), ("_sky", "Sky"), ("_underwater", "Underwater"), ("_cave", "Cave")):
        usdz_path = DEBUG / f"{display}{suffix}.usdz"
        _run_usdz(STRUCTURE_OUT / f"{name}{suffix}.nbt", usdz_path, None)
        usdz_by_label[label] = usdz_path
    run(
        "structura_render.usdz_variants", dir_ / f"{display}.usdz",
        *(f"{label}={path}" for label, path in usdz_by_label.items()),
    )


VARIANT_FNS = {
    "ground": house_variant_ground,
    "water": house_variant_water,
    "seabed": house_variant_seabed,
    "underground": house_variant_underground,
    "nether": house_variant_nether,
}


def batch_convert_and_check(schem: Path, base: str, canon: Path, debris_log, quality_log) -> None:
    run("structura_core.convert_legacy", schem, canon)

    tiny_out = run_capture(
        "structura_core.largest_component", canon, canon, "--mode", "tiny", "--max-size", 6,
    ).strip()
    line = f"tiny-cleanup {base}: {tiny_out}"
    print(line)
    debris_log.write(line + "\n")

    if not tiny_out.startswith("mode=tiny removed=0"):
        body = tiny_out[len("mode=tiny "):] if tiny_out.startswith("mode=tiny ") else tiny_out
        notes_md = ROOT / "notes" / canon.relative_to(ROOT / "canonical").with_suffix(".md")
        existing = notes_md.read_text() if notes_md.exists() else None
        if existing is None or body not in existing:
            notes_md.parent.mkdir(parents=True, exist_ok=True)
            with open(notes_md, "a") as f:
                if existing is None:
                    f.write(f"Source: {schem}\n")
                f.write(
                    f"\n## Auto-cleanup ({date.today():%Y-%m-%d}, batch, not human-reviewed)\n"
                    f"{body}\n"
                    "Each fragment was <=6 blocks and disconnected from the main structure\n"
                    "(largest_component.py --mode tiny). Confidently noise by size, but\n"
                    "nobody has looked -- flag here if this turns out to have removed\n"
                    "something intentional.\n"
                )

    report_out = run_capture("structura_core.largest_component", canon, "--report-only")
    for report_line in report_out.splitlines():
        line = f"debris-check {base}: {report_line}"
        print(line)
        debris_log.write(line + "\n")

    report_json = run_capture("structura_core.analyze", canon, "--json")
    data = json.loads(report_json)
    for warning in data.get("warnings", []):
        line = f"{base}: {warning}"
        print(line)
        quality_log.write(line + "\n")
    data["base"] = base
    with open(BUILD / "structures_index.ndjson", "a") as f:
        f.write(json.dumps(data) + "\n")


def run_batch(src_dir: Path, canon_dir: Path, out_dir: Path, process_fn, skip=()) -> None:
    tag = re.sub(r"_+", "_", re.sub(r"[^A-Za-z0-9]", "_", str(src_dir))).strip("_").lower()
    fail_log_path = BUILD / f"batch_{tag}_failures.txt"
    debris_log_path = BUILD / f"batch_{tag}_debris.txt"
    quality_log_path = BUILD / f"batch_{tag}_quality.txt"
    prepare_build(BUILD)
    canon_dir.mkdir(parents=True, exist_ok=True)
    out_dir.mkdir(parents=True, exist_ok=True)

    limit = int(os.environ["BATCH_LIMIT"]) if "BATCH_LIMIT" in os.environ else None
    force = bool(os.environ.get("BATCH_FORCE"))
    processed = 0
    failures = []

    with open(fail_log_path, "w") as fail_log, \
         open(debris_log_path, "w") as debris_log, \
         open(quality_log_path, "w") as quality_log:
        for index, schem in enumerate(sorted(src_dir.glob("*.schematic")), start=1):
            base = schem.stem
            if base in skip:
                continue
            name = slugify(base)
            salt = salt_for(name)
            marker = out_dir / base / f"{base}.usdz"
            if marker.exists() and not force:
                print(f"=== [{index}] {base} -> already built, skip (BATCH_FORCE=1 to redo) ===")
                continue
            processed += 1
            if limit is not None and processed > limit:
                break
            print(f"=== [{index}] {base} -> {name} (salt={salt}) ===")
            try:
                process_fn(schem, base, name, salt, canon_dir, out_dir, debris_log, quality_log)
                print(f"OK: {base}")
            except Exception as error:
                print(f"FAILED: {base} ({error})")
                failures.append(base)
                fail_log.write(f"FAILED: {base}\n")

    print("done. failures:")
    print("\n".join(failures))
    print("possible debris (human review, not auto-removed):")
    for line in debris_log_path.read_text().splitlines():
        if "removed=0 " not in line:
            print(line)
    print("quality warnings (human review, nothing auto-cleaned):")
    print(quality_log_path.read_text())


def process_house(
    schem: Path, base: str, name: str, salt: int, canon_dir: Path, out_dir: Path,
    debris_log, quality_log, max_depth: int, showcase: set,
    base_y_overrides: dict, max_depth_overrides: dict,
) -> None:
    canon = canon_dir / f"{base}.nbt"
    dir_ = out_dir / base
    base_y = base_y_overrides.get(base)
    max_depth = max_depth_overrides.get(base, max_depth)
    batch_convert_and_check(schem, base, canon, debris_log, quality_log)
    house_loot(canon, name)
    if base in showcase:
        house_finish_showcase(name, base, dir_)
        return
    house_variant_terrain(name, base, salt + 1, max_depth, base_y)
    house_variant_sky(name, base, salt + 2, max_depth, base_y)
    house_variant_underwater(name, base, salt + 3, max_depth, base_y)
    house_variant_cave(name, base, max_depth, base_y)
    house_finish(name, base, dir_)


def process_single(
    schem: Path, base: str, name: str, salt: int, canon_dir: Path, out_dir: Path,
    debris_log, quality_log, variant_fn_name: str, extra_args: tuple,
    base_y_overrides: dict,
) -> None:
    canon = canon_dir / f"{base}.nbt"
    dir_ = out_dir / base
    base_y = base_y_overrides.get(base)
    batch_convert_and_check(schem, base, canon, debris_log, quality_log)
    house_loot(canon, name)
    VARIANT_FNS[variant_fn_name](name, base, salt, *extra_args, base_y=base_y)
    label = variant_fn_name.upper()
    house_finish_single(name, base, dir_, label)


@dataclass
class HouseFolderJob:
    src_dir: Path
    canon_dir: Path
    out_dir: Path
    max_depth: int = 20
    skip: frozenset = field(default_factory=frozenset)
    showcase: frozenset = field(default_factory=frozenset)
    base_y_overrides: dict = field(default_factory=dict)
    max_depth_overrides: dict = field(default_factory=dict)

    def run(self) -> None:
        run_batch(
            self.src_dir, self.canon_dir, self.out_dir,
            lambda *a: process_house(
                *a, max_depth=self.max_depth, showcase=self.showcase,
                base_y_overrides=self.base_y_overrides,
                max_depth_overrides=self.max_depth_overrides,
            ),
            skip=self.skip,
        )


@dataclass
class SingleVariantJob:
    src_dir: Path
    canon_dir: Path
    out_dir: Path
    variant_fn: str
    skip: frozenset = field(default_factory=frozenset)
    extra_args: tuple = ()
    base_y_overrides: dict = field(default_factory=dict)

    def run(self) -> None:
        run_batch(
            self.src_dir, self.canon_dir, self.out_dir,
            lambda *a: process_single(
                *a, variant_fn_name=self.variant_fn, extra_args=self.extra_args,
                base_y_overrides=self.base_y_overrides,
            ),
            skip=self.skip,
        )


SCHEMATICS = ROOT / "sources" / "schematics-structpro"
CANONICAL = ROOT / "canonical" / "schematics-structpro"
RENDERS = ROOT / "renders" / "schematics-structpro"

BATCH_JOBS = {
    "stone": HouseFolderJob(
        SCHEMATICS / "Village/MedivalTown/Stone", CANONICAL / "Village/MedivalTown/Stone",
        RENDERS / "Village/MedivalTown/Stone", max_depth=20,
        skip=frozenset({"[Otium]HalfTimberedHouse", "[DaveGR]FantasyMedieval"}),
        max_depth_overrides={"[AManofKent]NiceVillageTrain": 40},
    ),
    "castle_normal": HouseFolderJob(
        SCHEMATICS / "Common/Castle/Normal", CANONICAL / "Common/Castle/Normal",
        RENDERS / "Common/Castle/Normal", max_depth=20,
    ),
    "generator": SingleVariantJob(
        SCHEMATICS / "Common/Generator", CANONICAL / "Common/Generator",
        RENDERS / "Common/Generator", variant_fn="ground",
    ),
    "nether": SingleVariantJob(
        SCHEMATICS / "Common/Nether", CANONICAL / "Common/Nether", RENDERS / "Common/Nether",
        variant_fn="nether", skip=frozenset({
            "[Bibi]NetherFortress", "[Eposnix]NetherFortress",
            "[Gayman]BetterNetherfortressunfinished", "[MegaConcombre]NetherFortress2.0",
            "[Smally2189]Netherfortress",
        }),
    ),
    "underground": SingleVariantJob(
        SCHEMATICS / "Underground", CANONICAL / "Underground", RENDERS / "Underground",
        variant_fn="underground",
        extra_args=(int(os.environ.get("UNDERGROUND_START_HEIGHT", -20)),),
    ),
    "water": SingleVariantJob(
        SCHEMATICS / "Water", CANONICAL / "Water", RENDERS / "Water", variant_fn="water",
    ),
    "underwater_source": SingleVariantJob(
        SCHEMATICS / "Underwater", CANONICAL / "Underwater", RENDERS / "Underwater",
        variant_fn="seabed",
    ),
}


@dataclass
class NamedHouse:
    key: str
    src: Path
    display: str
    dir: Path
    salt_terrain: int
    salt_sky: int
    salt_underwater: int
    max_depth: int
    base_y: Optional[int] = None

    def run(self) -> None:
        prepare_build(BUILD)
        house_loot(self.src, self.key)
        house_variant_terrain(
            self.key, self.display, self.salt_terrain, self.max_depth, self.base_y,
        )
        house_variant_sky(
            self.key, self.display, self.salt_sky, self.max_depth, self.base_y,
        )
        house_variant_underwater(
            self.key, self.display, self.salt_underwater, self.max_depth, self.base_y,
        )
        house_variant_cave(self.key, self.display, self.max_depth, self.base_y)
        house_finish(self.key, self.display, self.dir)


@dataclass
class CombinedRenderShowcase:
    display: str
    dir: Path

    def run(self) -> None:
        prepare_build(BUILD)
        block_source = ROOT / "sources/block_gallery/block_gallery.nbt"
        probe_source = ROOT / "sources/render_probe/render_probe.nbt"
        run_script("tools/build_block_gallery.py", block_source)
        self.dir.mkdir(parents=True, exist_ok=True)
        run("structura_render.projections", block_source, self.dir / "original_projections.png")

        with tempfile.TemporaryDirectory(prefix="showcase-pages-", dir=DEBUG) as raw:
            page_dir = Path(raw)
            run_script("tools/build_render_probe.py", probe_source, "--pages", page_dir)
            variants = []
            blocks_usdz = page_dir / "00_blocks.usdz"
            _run_usdz(block_source, blocks_usdz, None)
            variants.append(("Blocks", blocks_usdz))
            for page in sorted(page_dir.glob("*.nbt")):
                output = page.with_suffix(".usdz")
                _run_usdz(page, output, None)
                label = "".join(
                    part.title() for part in page.stem.split("_", 1)[-1].split("_")
                )
                variants.append((label, output))
            run(
                "structura_render.usdz_variants", self.dir / f"{self.display}.usdz",
                *(f"{label}={path}" for label, path in variants),
                "--set-name", "Page", "--default", "Blocks",
            )


NAMED_SHOWCASES = {
    "block_gallery": CombinedRenderShowcase(
        display="block_gallery",
        dir=ROOT / "renders/block_gallery/block_gallery",
    ),
}


NAMED_HOUSES = {
    "davegr_house": NamedHouse(
        key="davegr_house",
        src=CANONICAL / "Village/MedivalTown/Stone/[DaveGR]FantasyMedieval.nbt",
        display="[DaveGR]FantasyMedieval",
        dir=RENDERS / "Village/MedivalTown/Stone/[DaveGR]FantasyMedieval",
        salt_terrain=918274, salt_sky=918284, salt_underwater=918286, max_depth=20,
        base_y=-1,
    ),
    "half_timbered_house": NamedHouse(
        key="half_timbered_house",
        src=CANONICAL / "Village/MedivalTown/Stone/[Otium]HalfTimberedHouse.nbt",
        display="[Otium]HalfTimberedHouse",
        dir=RENDERS / "Village/MedivalTown/Stone/[Otium]HalfTimberedHouse",
        salt_terrain=918278, salt_sky=918282, salt_underwater=918280, max_depth=13,
    ),
}

REGENERATE_ALL_ORDER = (
    list(NAMED_HOUSES) + list(NAMED_SHOWCASES) +
    ["stone", "underground", "nether", "water", "underwater_source", "generator", "castle_normal"]
)


def build_all(world: Optional[str]) -> None:
    prepare_build(BUILD, clean=True)
    for house in NAMED_HOUSES.values():
        house.run()
    if world:
        datapacks = (
            Path.home() / "Library/Application Support/minecraft/saves"
            / world / "datapacks" / "structura-dev"
        )
        data_dir = datapacks / "data"
        data_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["rsync", "-a", "--delete", f"{BUILD / 'data'}/", f"{data_dir}/"], check=True,
        )
        (datapacks / "pack.mcmeta").write_bytes((BUILD / "pack.mcmeta").read_bytes())
        print(f"deployed clean pack -> {world}")


def regenerate_all() -> None:
    for key in REGENERATE_ALL_ORDER:
        (NAMED_HOUSES.get(key) or NAMED_SHOWCASES.get(key) or BATCH_JOBS[key]).run()


def main() -> None:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)

    build_parser = sub.add_parser("build-all")
    build_parser.add_argument("world", nargs="?")

    sub.add_parser("regenerate-all")

    house_parser = sub.add_parser("house")
    house_parser.add_argument("name", choices=sorted(NAMED_HOUSES))

    batch_parser = sub.add_parser("batch")
    batch_parser.add_argument("job", choices=sorted(BATCH_JOBS))

    showcase_parser = sub.add_parser("showcase")
    showcase_parser.add_argument("name", choices=sorted(NAMED_SHOWCASES))

    args = parser.parse_args()
    if args.command == "build-all":
        build_all(args.world)
    elif args.command == "regenerate-all":
        regenerate_all()
    elif args.command == "house":
        NAMED_HOUSES[args.name].run()
    elif args.command == "batch":
        BATCH_JOBS[args.job].run()
    elif args.command == "showcase":
        NAMED_SHOWCASES[args.name].run()


if __name__ == "__main__":
    main()
