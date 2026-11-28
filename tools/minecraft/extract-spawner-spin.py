import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from client_probe import InstalledClient, JavaCapture

parser = argparse.ArgumentParser(description="Capture native spawner client ticks and render transforms without a world or client copy")
parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, "Native spawner spin capture")
source = Path(__file__).with_name("ExtractSpawnerSpin.java").resolve()
scope = "Actual dby clientTick with supplied nearby-player boolean and no-op particles, native Delay/spin/oldSpin and ghp render transforms; eight delays, continuous/interrupted presence, 25 ticks and three partial ticks. Nearby-player distance predicate itself is not intercepted or verified. Original signed 1.21.1 client, no world files, AI, windows, downloads, mappings or client copy."
record = {"client_sha256": capture.client_sha256, "source_sha256": hashlib.sha256(source.read_bytes()).hexdigest(), "scope": scope, "processes": capture.processes}
try:
    with tempfile.TemporaryDirectory(prefix="structura-spawner-spin-") as temporary:
        directory = Path(temporary)
        classpath = InstalledClient(args.minecraft, "1.21.1", 3955).classpath(directory)
        javac, java = capture.tools("javac", "java")
        capture.run([javac, "-J-Xmx256m", "-J-XX:ActiveProcessorCount=2", "-cp", classpath, "-d", str(directory), str(source)], directory, "compile.log")
        capture.run([java, "-Xmx256m", "-XX:ActiveProcessorCount=2", "-Djava.awt.headless=true", "-cp", classpath, "dev.structura.tools.ExtractSpawnerSpin"], directory, "capture.log")
        text = (capture.output / "capture.log").read_text().split("STRUCTURA_SPAWNER_SPIN=", 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native["version"] != "1.21.1" or len(native["samples"]) != 400:
            raise ValueError("Incomplete native spawner spin capture")
        native.update(client_sha256=capture.client_sha256, scope=scope)
        fixture = capture.output / "NativeSpawnerSpin.json"
        fixture.write_text(json.dumps(native, separators=(",", ":"), sort_keys=True) + "\n")
        record["fixture_sha256"] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (capture.output / "provenance.json").write_text(json.dumps(record, indent=2) + "\n")
print(fixture)
