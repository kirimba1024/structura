import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser(description="Capture vanilla 1.21.1 idle poses without a world, window or client copy")
parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
client = args.minecraft / "versions/1.21.1/1.21.1.jar"
metadata = json.loads(client.with_suffix(".json").read_text())
if hashlib.sha1(client.read_bytes()).hexdigest() != metadata["downloads"]["client"]["sha1"]:
    raise ValueError("Local client does not match Minecraft 1.21.1 metadata")
source = Path(__file__).with_name("ExtractEntityIdle.java").resolve()
libraries = [args.minecraft / "libraries" / value["downloads"]["artifact"]["path"] for value in metadata["libraries"] if "artifact" in value.get("downloads", {})]
output = args.output.resolve()
output.mkdir(parents=True, exist_ok=False)
processes = []

def run(command, directory, name):
    started = time.monotonic()
    with (output / name).open("w") as log:
        process = subprocess.Popen(command, cwd=directory, stdout=log, stderr=subprocess.STDOUT)
        code = process.wait()
    processes.append({"command": command, "pid": process.pid, "seconds": time.monotonic() - started, "exit_code": code, "log": name})
    if code:
        raise RuntimeError(f"Native idle capture failed; see {output / name}")

try:
    with tempfile.TemporaryDirectory(prefix="structura-entity-idle-") as temporary:
        directory = Path(temporary)
        classpath = os.pathsep.join(map(str, [directory, client, *[p for p in libraries if p.is_file()]]))
        run(["javac", "-J-Xmx256m", "-J-XX:ActiveProcessorCount=2", "-cp", classpath, "-d", str(directory), str(source),
             str(source.with_name("ExtractEntityLocomotion.java")), str(source.with_name("ExtractEntityAnimations.java"))], directory, "compile.log")
        run(["java", "-Xmx256m", "-XX:ActiveProcessorCount=2", "-cp", classpath, "dev.structura.tools.ExtractEntityIdle"], directory, "capture.log")
        text = (output / "capture.log").read_text().split("STRUCTURA_ENTITY_IDLE=", 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native["version"] != "1.21.1" or len(native["samples"]) != 56:
            raise ValueError("Incomplete native idle capture")
        native["client_sha256"] = hashlib.sha256(client.read_bytes()).hexdigest()
        native["source_sha256"] = hashlib.sha256(source.read_bytes()).hexdigest()
        native["scope"] = "Native setupAnim in water with zero limb motion, humanoid arms and adult/baby sleeping fox; no world, window or client copy"
        native["support_sources_sha256"] = {name: hashlib.sha256(source.with_name(name).read_bytes()).hexdigest()
                                             for name in ["ExtractEntityLocomotion.java", "ExtractEntityAnimations.java"]}
        (output / "NativeEntityIdle.json").write_text(json.dumps(native, separators=(",", ":"), sort_keys=True) + "\n")
finally:
    (output / "processes.json").write_text(json.dumps(processes, indent=2) + "\n")
print(output / "NativeEntityIdle.json")
