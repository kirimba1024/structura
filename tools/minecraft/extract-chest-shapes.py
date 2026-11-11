import argparse
import gzip
import hashlib
import json
import tempfile
from pathlib import Path

from client_probe import BLOCK_CONNECTION_CLIENTS, InstalledClient, run_profile


def main():
    parser = argparse.ArgumentParser(description="Capture chest placement/update shapes from installed Java clients without a game launch or downloads")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-bin", type=Path, required=True)
    parser.add_argument("--fixtures", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    report = {"records": [], "inputs": {}, "game_or_server_started": False, "downloads": False, "world_read": False}
    profiles = {}
    exports = ["--add-exports", "java.base/jdk.internal.org.objectweb.asm=ALL-UNNAMED"]
    try:
        with tempfile.TemporaryDirectory(prefix="structura-chest-shapes-") as temporary:
            folder = Path(temporary)
            source = Path(__file__).with_name("ExtractChestShapes.java").resolve()
            run_profile([str(args.java_bin / "javac"), *exports, "-d", str(folder), str(source)], folder, evidence / "compile.log", report["records"])
            for version, (data_version, classes) in BLOCK_CONNECTION_CLIENTS.items():
                client = InstalledClient(args.minecraft, version, data_version)
                classpath = client.classpath(folder)
                output = run_profile([str(args.java_bin / "java"), *exports, "-Djava.awt.headless=true", "-cp", classpath,
                    "dev.structura.tools.ExtractChestShapes", classes], folder, evidence / (version + ".log"), report["records"])
                profiles[str(data_version)] = json.loads(next(line.split("=", 1)[1] for line in output.splitlines() if line.startswith("CHEST_CASES=")))
                report["inputs"][version] = {"jar": str(client.path), "sha256": client.sha256}
        result = gzip.compress(json.dumps(profiles, separators=(",", ":"), sort_keys=True).encode(), mtime=0)
        args.fixtures.write_bytes(result)
        report.update(status="passed", bytes=len(result), sha256=hashlib.sha256(result).hexdigest())
    finally:
        (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({key: report[key] for key in ("status", "bytes", "sha256")}))


if __name__ == "__main__":
    main()
