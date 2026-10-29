import argparse
import gzip
import hashlib
import importlib.util
import json
import os
import tempfile
import zipfile
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description="Capture native stair corners from installed clients without downloads or a game launch")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-bin", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    spec = importlib.util.spec_from_file_location("horizontal", Path(__file__).with_name("extract-horizontal-connections.py"))
    helper = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(helper)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    report = {"records": [], "inputs": {}, "game_or_server_started": False, "downloads": False}
    profiles = {}
    try:
        with tempfile.TemporaryDirectory(prefix="structura-stair-shapes-") as temporary:
            folder = Path(temporary)
            source = Path(__file__).with_name("ExtractStairShapes.java").resolve()
            helper.run([str(args.java_bin / "javac"), "-d", str(folder), str(source)], folder, evidence / "compile.log", report["records"])
            for version, (data_version, classes) in helper.CONFIGS.items():
                jar = args.minecraft / "versions" / version / (version + ".jar")
                metadata = json.loads(jar.with_suffix(".json").read_text())
                raw = jar.read_bytes()
                assert hashlib.sha1(raw).hexdigest() == metadata["downloads"]["client"]["sha1"]
                with zipfile.ZipFile(jar) as archive:
                    assert json.loads(archive.read("version.json"))["world_version"] == data_version
                libraries = [args.minecraft / "libraries" / item["downloads"]["artifact"]["path"]
                             for item in metadata["libraries"] if "artifact" in item.get("downloads", {})]
                classpath = os.pathsep.join(map(str, [folder, jar, *[p for p in libraries if p.is_file()]]))
                output = helper.run([str(args.java_bin / "java"), "-Djava.awt.headless=true", "-cp", classpath,
                                     "dev.structura.tools.ExtractStairShapes", classes], folder, evidence / (version + ".log"), report["records"])
                profile = json.loads(next(line for line in output.splitlines() if line.startswith("STAIR_PROFILE=")).split("=", 1)[1])
                assert len(profile["states"]) == 8 and len(profile["results"]) == 52_488 and set(profile["results"]) == set("01234")
                profiles[str(data_version)] = profile
                report["inputs"][version] = {"jar": str(jar), "sha256": hashlib.sha256(raw).hexdigest(), "cases": len(profile["results"]), "kinds": len(profile["kinds"])}
        result = gzip.compress(json.dumps(profiles, separators=(",", ":"), sort_keys=True).encode(), mtime=0)
        args.output.write_bytes(result)
        report.update(status="passed", bytes=len(result), sha256=hashlib.sha256(result).hexdigest(), cases=sum(len(p["results"]) for p in profiles.values()))
    finally:
        (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({key: report[key] for key in ["status", "bytes", "sha256", "cases"]}))


if __name__ == "__main__":
    main()
