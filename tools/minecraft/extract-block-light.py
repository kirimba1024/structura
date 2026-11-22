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
    parser = argparse.ArgumentParser(description="Extract exact light properties and verify face unions from installed Minecraft clients")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-bin", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    profiles, inputs = {}, {}
    engines = {"1.20.4": "eei", "1.20.5": "enn", "1.21.1": "eov"}
    with tempfile.TemporaryDirectory(prefix="structura-block-light-") as temporary:
        directory = Path(temporary)
        sources = [Path(__file__).with_name(name) for name in ["ExtractBlockSupport.java", "ExtractBlockLight.java"]]
        subprocess.run([str(args.java_bin / "javac"), "-J-Xmx256m", "-J-XX:ActiveProcessorCount=2", "-d", str(directory), *map(str, sources)],
                       check=True, capture_output=True, text=True)
        for version, (data_version, classes) in BLOCK_CONNECTION_CLIENTS.items():
            client = InstalledClient(args.minecraft, version, data_version)
            command = [str(args.java_bin / "java"), "-Xmx512m", "-XX:ActiveProcessorCount=2", "-Djava.awt.headless=true", "-cp", client.classpath(directory),
                       "dev.structura.tools.ExtractBlockLight", classes, engines[version]]
            process = subprocess.Popen(command, cwd=directory, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            output, error = process.communicate()
            if process.returncode:
                raise subprocess.CalledProcessError(process.returncode, command, output, error)
            row = json.loads(next(line.split("=", 1)[1] for line in output.splitlines() if line.startswith("LIGHT_PROFILE=")))
            if row["count"] <= len(row["blocks"]) or not row["properties"] or not row["shapes"] or not row["pairs"]:
                raise ValueError("Incomplete native light profile")
            inputs[version] = {"sha256": client.sha256, "pid": process.pid, "states": row["count"], "unknown": row["unknown"],
                               "face_pairs": row["pairs"], "properties": len(row["properties"]), "shapes": len(row["shapes"])}
            profiles[str(data_version)] = {key: row[key] for key in ["blocks", "properties", "shapes"]}
    data = gzip.compress(json.dumps(profiles, sort_keys=True, separators=(",", ":")).encode(), mtime=0)
    args.output.write_bytes(data)
    print(json.dumps({"inputs": inputs, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}))


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.stderr.write((error.stderr or error.stdout or "")[-4096:])
        raise
