import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from client_probe import InstalledClient, JavaCapture

parser = argparse.ArgumentParser(description="Capture native dragon flap geometry without a world or a client copy")
parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, "Native dragon flap capture")
sources = [Path(__file__).with_name(name).resolve() for name in
           ("ExtractDragonFlap.java", "ExtractEntityLocomotion.java", "ExtractEntityAnimations.java", "ExtractEntityIdle.java")]
scope = "Actual gke$a model render, 390 face centers at seven flap phases for DragonPhase 0/5/6/7; constant zero flight history and renderer's +1 Z prefix, model-space pixels; no world, AI, window, mappings, downloads or client copy."
record = {"client_sha256": capture.client_sha256, "source_sha256": {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sources},
          "scope": scope, "processes": capture.processes}
try:
    with tempfile.TemporaryDirectory(prefix="structura-dragon-flap-") as temporary:
        directory = Path(temporary)
        classpath = InstalledClient(args.minecraft, "1.21.1", 3955).classpath(directory)
        javac, java = capture.tools("javac", "java")
        capture.run([javac, "-J-Xmx256m", "-J-XX:ActiveProcessorCount=2", "-cp", classpath, "-d", str(directory), *map(str, sources)], directory, "compile.log")
        capture.run([java, "-Xmx256m", "-XX:ActiveProcessorCount=2", "-Djava.awt.headless=true", "-cp", classpath, "dev.structura.tools.ExtractDragonFlap"], directory, "capture.log")
        text = (capture.output / "capture.log").read_text().split("STRUCTURA_DRAGON_FLAP=", 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native["version"] != "1.21.1" or len(native["samples"]) != 28:
            raise ValueError("Incomplete native dragon capture")
        native.update(client_sha256=capture.client_sha256, scope=scope)
        fixture = capture.output / "NativeDragonFlap.json"
        fixture.write_text(json.dumps(native, separators=(",", ":"), sort_keys=True) + "\n")
        record["fixture_sha256"] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (capture.output / "provenance.json").write_text(json.dumps(record, indent=2) + "\n")
print(fixture)
