import argparse
import gzip
import hashlib
import json
import tempfile
from pathlib import Path

from client_probe import BLOCK_CONNECTION_CLIENTS, InstalledClient, run_profile


def main():
    parser = argparse.ArgumentParser(description="Capture native stair corners from installed clients without downloads or a game launch")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-bin", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    report = {"records": [], "inputs": {}, "game_or_server_started": False, "downloads": False}
    profiles = {}
    try:
        with tempfile.TemporaryDirectory(prefix="structura-stair-shapes-") as temporary:
            folder = Path(temporary)
            source = Path(__file__).with_name("ExtractStairShapes.java").resolve()
            run_profile([str(args.java_bin / "javac"), "-d", str(folder), str(source)], folder, evidence / "compile.log", report["records"])
            for version, (data_version, classes) in BLOCK_CONNECTION_CLIENTS.items():
                client = InstalledClient(args.minecraft, version, data_version)
                classpath = client.classpath(folder)
                output = run_profile([str(args.java_bin / "java"), "-Djava.awt.headless=true", "-cp", classpath,
                                     "dev.structura.tools.ExtractStairShapes", classes], folder, evidence / (version + ".log"), report["records"])
                profile = json.loads(next(line for line in output.splitlines() if line.startswith("STAIR_PROFILE=")).split("=", 1)[1])
                assert len(profile["states"]) == 8 and len(profile["results"]) == 52_488 and set(profile["results"]) == set("01234")
                profiles[str(data_version)] = profile
                report["inputs"][version] = {"jar": str(client.path), "sha256": client.sha256, "cases": len(profile["results"]), "kinds": len(profile["kinds"])}
        result = gzip.compress(json.dumps(profiles, separators=(",", ":"), sort_keys=True).encode(), mtime=0)
        args.output.write_bytes(result)
        report.update(status="passed", bytes=len(result), sha256=hashlib.sha256(result).hexdigest(), cases=sum(len(p["results"]) for p in profiles.values()))
    finally:
        (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({key: report[key] for key in ["status", "bytes", "sha256", "cases"]}))


if __name__ == "__main__":
    main()
