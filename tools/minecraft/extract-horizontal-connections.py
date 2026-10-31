import argparse
import gzip
import hashlib
import json
import os
import subprocess
import tempfile
import zipfile
from pathlib import Path

CONFIGS = {
    "1.20.4": (3700, "aa,ahi,cwq,cws,djh,hx,cte,ash,n"),
    "1.20.5": (3837, "aa,alh,dfa,dfc,dsd,iz,dbo,awp,l"),
    "1.21.1": (3955, "ab,akt,dfy,dga,dtc,jd,dcl,awe,l"),
}


def run(command, directory, log, records):
    with log.open("w") as output:
        process = subprocess.Popen(command, cwd=directory, stdout=output, stderr=subprocess.STDOUT)
        code = process.wait()
    records.append({"command": command, "pid": process.pid, "exit_code": code, "log": str(log)})
    if code:
        raise RuntimeError(f"Local block connection profile extraction failed; see {log}")
    return log.read_text()


def main():
    parser = argparse.ArgumentParser(description="Extract horizontal block connection masks from installed Java clients without downloads or a game launch")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-bin", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    report = {"records": [], "inputs": {}, "profiles": {}, "game_or_server_started": False, "world_read": False}
    profiles = {}
    try:
        with tempfile.TemporaryDirectory(prefix="structura-horizontal-profile-") as temporary:
            directory = Path(temporary)
            source = Path(__file__).with_name("ExtractHorizontalConnections.java").resolve()
            run([str(args.java_bin.resolve() / "javac"), "-d", str(directory), str(source)], directory,
                evidence / "compile.log", report["records"])
            for version, (data_version, classes) in CONFIGS.items():
                jar = args.minecraft / "versions" / version / (version + ".jar")
                metadata = json.loads(jar.with_suffix(".json").read_text())
                raw = jar.read_bytes()
                if hashlib.sha1(raw).hexdigest() != metadata["downloads"]["client"]["sha1"]:
                    raise ValueError(f"Client bytes do not match installed metadata: {jar}")
                with zipfile.ZipFile(jar) as archive:
                    if json.loads(archive.read("version.json"))["world_version"] != data_version:
                        raise ValueError(f"Wrong DataVersion: {jar}")
                    folder = "block" if version == "1.21.1" else "blocks"
                    def tag(name):
                        result = []
                        for value in json.loads(archive.read(f"data/minecraft/tags/{folder}/{name}.json"))["values"]:
                            if not isinstance(value, str):
                                raise ValueError("The connection profile requires known vanilla tag entries")
                            result.extend(tag(value.removeprefix("#minecraft:")) if value.startswith("#minecraft:") else [value])
                        return result
                    wooden, walls, overrides, shulkers = (tag(name) for name in ("wooden_fences", "walls", "wall_post_override", "shulker_boxes"))
                report["inputs"][version] = {"jar": str(jar.resolve()), "sha256": hashlib.sha256(raw).hexdigest()}
                libraries = [args.minecraft / "libraries" / item["downloads"]["artifact"]["path"]
                             for item in metadata["libraries"] if "artifact" in item.get("downloads", {})]
                classpath = os.pathsep.join(map(str, [directory, jar.resolve(), *[p.resolve() for p in libraries if p.is_file()]]))
                text = run([str(args.java_bin.resolve() / "java"), "-Djava.awt.headless=true", "-cp", classpath,
                            "dev.structura.tools.ExtractHorizontalConnections", classes, ",".join(wooden), ",".join(walls), ",".join(overrides), "k", "q", ",".join(shulkers)], directory,
                           evidence / (version + ".log"), report["records"])
                marker = next(line for line in text.splitlines() if line.startswith("HORIZONTAL_PROFILE="))
                profile = json.loads(marker.split("=", 1)[1])
                profile["wooden"] = wooden
                profile["walls"] = walls
                cases = json.loads(next(line for line in text.splitlines() if line.startswith("WALL_CASES=")).split("=", 1)[1])
                (evidence / (version + "-wall-cases.json")).write_text(json.dumps(cases, separators=(",", ":")) + "\n")
                if not profile["blocks"] or not profile["panes"] or not profile["stairs"] or profile["states"] <= len(profile["blocks"]):
                    raise ValueError("The client did not enumerate its block states")
                for rule in profile["blocks"].values():
                    if any(not 0 <= value <= 0x7FFFFFFFFF for value in [rule["mask"], *rule["variants"].values()]):
                        raise ValueError("A connection mask exceeds its verified layout")
                profiles[str(data_version)] = profile
                report["profiles"][version] = {"states": profile["states"], "blocks": len(profile["blocks"])}
        result = gzip.compress(json.dumps(profiles, separators=(",", ":"), sort_keys=True).encode(), mtime=0)
        args.output.write_bytes(result)
        report.update({"status": "passed", "output": str(args.output.resolve()), "bytes": len(result), "sha256": hashlib.sha256(result).hexdigest()})
    finally:
        (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({key: report[key] for key in ["status", "profiles", "bytes", "sha256"]}))


if __name__ == "__main__":
    main()
