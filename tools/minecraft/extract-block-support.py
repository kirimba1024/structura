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
    parser = argparse.ArgumentParser(description="Generate block support masks from installed vanilla clients without opening a game or world")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-bin", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    profiles, inputs = {}, {}
    with tempfile.TemporaryDirectory(prefix="structura-block-support-") as temporary:
        directory = Path(temporary)
        source = Path(__file__).with_name("ExtractBlockSupport.java")
        subprocess.run([str(args.java_bin / "javac"), "-J-Xmx256m", "-J-XX:ActiveProcessorCount=2", "-d", str(directory), str(source)], check=True, capture_output=True, text=True)
        for version, (data_version, classes) in BLOCK_CONNECTION_CLIENTS.items():
            client = InstalledClient(args.minecraft, version, data_version)
            result = subprocess.run([str(args.java_bin / "java"), "-Xmx512m", "-XX:ActiveProcessorCount=2", "-Djava.awt.headless=true", "-cp", client.classpath(directory),
                                     "dev.structura.tools.ExtractBlockSupport", classes], cwd=directory, check=True, capture_output=True, text=True)
            marker = next(line for line in result.stdout.splitlines() if line.startswith("SUPPORT_PROFILE="))
            profile = json.loads(marker.split("=", 1)[1])
            rules = profile["blocks"]
            if not rules or profile["states"] <= len(rules):
                raise ValueError("The installed client did not enumerate block states")
            for rule in rules.values():
                required = (1 << 44) | (1 << 46) | (1 << 49)
                if any(not 0 <= value < 1 << 50 or value & required != required for value in [rule["mask"], *rule["variants"].values()]):
                    raise ValueError("A block support mask exceeds its layout")
            profiles[str(data_version)] = rules
            inputs[version] = {"sha256": client.sha256, "states": profile["states"], "blocks": len(rules)}
    data = gzip.compress(json.dumps(profiles, sort_keys=True, separators=(",", ":")).encode(), mtime=0)
    args.output.write_bytes(data)
    print(json.dumps({"inputs": inputs, "output": str(args.output), "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}))


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.stderr.write((error.stderr or error.stdout or "")[-4096:])
        raise
