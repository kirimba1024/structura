import argparse
import json
from math import isfinite
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
from time import monotonic
from urllib.parse import unquote, urlsplit


ROOT = Path(__file__).resolve().parents[1]
EDIT = ROOT / "libs/structura-edit"
GRAPHICS_TESTS = ('action_state', 'overview_layout', 'world_ui', 'scene_geometry', 'scene_overlay', 'scene_resources')
SMOKES = (
    ("building_workflow", "--visible", "--output", "{output}/building"),
    ("placement_tools", "--output", "{output}/placement"),
    ("object_search",),
    ("nbt_batch",),
    ("world_edit",),
    ("camera_maps",),
    ("visual_details",),
    ("height_slice",),
    ("overview", "--visible", "--output", "{output}/overview.json"),
    ("navigation",),
)


def markdown_body(path):
    return re.sub(r"^(`{3,}|~{3,}).*?^\1[^\n]*$", "", path.read_text(encoding="utf-8"), flags=re.M | re.S)


def anchors(path):
    result, counts = set(), {}
    for heading in re.findall(r"^#{1,6}\s+(.+?)\s*#*\s*$", markdown_body(path), re.M):
        slug = re.sub(r"[^\w\-\s]", "", heading.lower()).replace(" ", "-")
        index = counts.get(slug, 0)
        counts[slug] = index + 1
        result.add(f"{slug}-{index}" if index else slug)
    return result


def check_links(paths):
    errors = []
    for source in paths:
        for match in re.finditer(r"\[[^\]\n]*\]\((<[^>]+>|[^)\s]+)(?:\s+\"[^\"]*\")?\)", markdown_body(source)):
            link = urlsplit(match.group(1).strip("<>"))
            if link.scheme or link.netloc or link.path.startswith("/"):
                continue
            target = (source.parent / unquote(link.path)).resolve() if link.path else source
            if not target.exists():
                errors.append(f"{source}: missing {match.group(1)}")
            elif link.fragment and target.suffix == ".md" and unquote(link.fragment) not in anchors(target):
                errors.append(f"{source}: missing anchor {match.group(1)}")
    if errors:
        raise ValueError("\n".join(errors))
    return len(paths)


def check_docs():
    paths = [ROOT / name for name in ("README.md", "AGENTS.md", "DEVELOPMENT.md", "UI.md", "EXPERIENCE.md")]
    paths += sorted((ROOT / "swiftmetal").glob("*.md"))
    paths += [EDIT / "README.md", EDIT / "packaging/README.md", EDIT / "docs/archive/README.md"]
    paths += sorted((EDIT / "docs").glob("*.md"))
    count = check_links(paths)
    print(f"Local links passed: {count} active documents", flush=True)


def stop_process(process):
    if os.name == "posix":
        try:
            os.killpg(process.pid, signal.SIGTERM)
        except ProcessLookupError:
            process.wait()
            return
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    else:
        subprocess.run(["taskkill", "/PID", str(process.pid), "/T", "/F"], check=False, capture_output=True)
    process.wait()


def run_step(name, command, cwd, output, timeout, *, offscreen=False):
    log = output / f"{name}.log"
    env = dict(os.environ, STRUCTURA_EDIT_DATA=str(output / name / "data"),
               AMULET_LEVEL_CACHE_DIR=str(output / name / "amulet-cache"), PYTHONUNBUFFERED="1",
               PYTHONIOENCODING="utf-8")
    if offscreen:
        env['QT_QPA_PLATFORM'] = 'offscreen'
    record = dict(name=name, command=command, cwd=str(cwd), log=str(log), status="failed")
    started = monotonic()
    print(f"Running {name}: {log}", flush=True)
    with log.open("w", encoding="utf-8") as stream:
        try:
            process = subprocess.Popen(command, cwd=cwd, env=env, stdout=stream, stderr=subprocess.STDOUT,
                                       start_new_session=os.name == "posix")
            try:
                record["exit_code"] = process.wait(timeout=timeout)
                record["status"] = "passed" if record["exit_code"] == 0 else "failed"
            except (subprocess.TimeoutExpired, KeyboardInterrupt) as error:
                record["status"] = "timeout" if isinstance(error, subprocess.TimeoutExpired) else "interrupted"
            finally:
                stop_process(process)
        except OSError as error:
            record["error"] = str(error)
            stream.write(str(error) + "\n")
    record["seconds"] = round(monotonic() - started, 3)
    print(f"{name}: {record['status']} ({record['seconds']}s)", flush=True)
    return record


def steps(mode, output):
    runtime = ROOT / (".venv-edit/Scripts/python.exe" if os.name == "nt" else ".venv-edit/bin/python")
    python = str(runtime) if runtime.exists() else sys.executable
    if mode in ("docs", "cpu", "fast", "full"):
        yield "docs", [python, str(__file__), "_links"], ROOT
    if mode in ("cpu", "fast", "full"):
        ruff = ROOT / (".venv/Scripts/ruff.exe" if os.name == "nt" else ".venv/bin/ruff")
        lint = [str(ruff)] if ruff.exists() else [shutil.which("ruff")] if shutil.which("ruff") else [python, "-m", "ruff"]
        yield "ruff", [*lint, "check", "libs/structura-core/src", "libs/structura-render/src",
                       "libs/structura-edit/src", "libs/structura-edit/tests", "tools/check_edit.py", "tools/test_check_edit.py"], ROOT
        yield "mypy", [python, "-m", "mypy"], EDIT
        yield "lod_runtime", [python, "-c", "import structura_render.lod_rectangles; import structura_render.voxel_lod"], ROOT
        excluded = [f'--ignore={EDIT / "tests" / ("test_" + name + ".py")}' for name in GRAPHICS_TESTS] if mode == 'cpu' else []
        yield "pytest", [python, "-m", "pytest", "-q", *excluded, "libs/structura-core/tests", "libs/structura-edit/tests",
                         "libs/structura-render/tests/test_lod_geometry.py", "libs/structura-render/tests/test_voxel_lod.py",
                         "libs/structura-render/tests/test_packets.py", "libs/structura-render/tests/test_packet_atlas.py",
                         "libs/structura-render/tests/test_shading.py", "tools/test_check_edit.py"], ROOT
    if mode in ("native", "full"):
        for name, *args in SMOKES:
            command = [python, str(EDIT / "tests" / f"smoke_{name}.py")]
            yield name, [*command, *(arg.format(output=output) for arg in args)], ROOT


def main():
    if sys.argv[1:] == ["_links"]:
        check_docs()
        return 0
    parser = argparse.ArgumentParser(description="Run the editor's mandatory workspace checks sequentially.")
    parser.add_argument("mode", choices=("docs", "cpu", "fast", "native", "full"))
    parser.add_argument("--output", type=Path)
    parser.add_argument("--timeout", type=float, default=300)
    args = parser.parse_args()
    if not isfinite(args.timeout) or args.timeout <= 0:
        parser.error("--timeout must be finite and positive")
    if args.output:
        output = args.output.resolve()
        output.mkdir(parents=True, exist_ok=False)
    else:
        output = Path(tempfile.mkdtemp(prefix="structura-check-"))
    report = dict(mode=args.mode, status="running", steps=[])
    result = output / "result.json"
    result.write_text(json.dumps(report, indent=2) + "\n")
    try:
        for name, command, cwd in steps(args.mode, output):
            step = run_step(name, command, cwd, output, args.timeout, offscreen=args.mode == 'cpu')
            report["steps"].append(step)
            result.write_text(json.dumps(report, indent=2) + "\n")
            if step["status"] != "passed":
                return 1
        report["status"] = "passed"
        return 0
    finally:
        if report["status"] == "running":
            report["status"] = "failed"
        result.write_text(json.dumps(report, indent=2) + "\n")
        print(f"{report['status']}: {result}", flush=True)


if __name__ == "__main__":
    sys.exit(main())
