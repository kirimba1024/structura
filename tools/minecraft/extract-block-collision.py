import argparse
import gzip
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile

from client_probe import BLOCK_CONNECTION_CLIENTS, InstalledClient


def main():
    parser = argparse.ArgumentParser(description="Extract collision shapes from installed vanilla clients without opening a game or world")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-bin", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    profiles, shapes, inputs = {}, {}, {}
    with tempfile.TemporaryDirectory(prefix="structura-block-collision-") as temporary:
        directory = Path(temporary)
        sources = [Path(__file__).with_name(name) for name in ("ExtractBlockSupport.java", "ExtractBlockCollision.java")]
        subprocess.run([str(args.java_bin / "javac"), "-J-Xmx256m", "-J-XX:ActiveProcessorCount=2", "-d", str(directory), *map(str, sources)],
                       check=True, capture_output=True, text=True)
        for version, (data_version, classes) in BLOCK_CONNECTION_CLIENTS.items():
            client = InstalledClient(args.minecraft, version, data_version)
            command = [str(args.java_bin / "java"), "-Xmx512m", "-XX:ActiveProcessorCount=2", "-Djava.awt.headless=true", "-cp",
                       client.classpath(directory), "dev.structura.tools.ExtractBlockCollision", classes]
            process = subprocess.Popen(command, cwd=directory, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            output, error = process.communicate()
            if process.returncode:
                raise subprocess.CalledProcessError(process.returncode, command, output, error)
            row = json.loads(next(line.split("=", 1)[1] for line in output.splitlines() if line.startswith("COLLISION_PROFILE=")))
            if row["states"] <= len(row["blocks"]) or not row["contextual"] or len(row["shapes"]) <= 2:
                raise ValueError("Incomplete native collision profile")
            inputs[version] = {"sha256": client.sha256, "pid": process.pid, "states": row["states"], "contextual": row["contextual"],
                               "blocks": len(row["blocks"]), "shapes": len(row["shapes"])}
            indices = [shapes.setdefault(tuple(map(tuple, shape)), len(shapes)) for shape in row["shapes"]]
            def index(value):
                return indices[value] if value >= 0 else value
            profiles[str(data_version)] = {name: {"base": index(rule["base"]),
                "variants": {state: index(value) for state, value in rule["variants"].items()}}
                for name, rule in row["blocks"].items()}
    profile = {"blocks": profiles, "shapes": list(shapes)}
    data = gzip.compress(json.dumps(profile, sort_keys=True, separators=(",", ":")).encode(), mtime=0)
    args.output.write_bytes(data)
    print(json.dumps({"inputs": inputs, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}))


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.stderr.write((error.stderr or error.stdout or "")[-4096:])
        raise
