import argparse
import hashlib
import json
from pathlib import Path
import tempfile

from client_probe import JavaCapture, InstalledClient

parser = argparse.ArgumentParser(description="Capture native experience-orb vertices, icons and colors without a world or window")
parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
capture = JavaCapture(args.minecraft, args.output, "Native experience orb capture")
source = Path(__file__).with_name("ExtractExperienceOrb.java").resolve()
scope = "Actual gkn render and btc icon getter, four final vertices/UV/RGBA before the name-tag boundary; 24 signed-short values, five runtime tick counts and three partial ticks; native camera quaternion identity, Unsafe-allocated renderer/entity/dispatcher; no model recreation, world, window, downloads, mappings or client copy."
record = {"client_sha256": capture.client_sha256, "source_sha256": hashlib.sha256(source.read_bytes()).hexdigest(), "scope": scope, "processes": capture.processes}
try:
    with tempfile.TemporaryDirectory(prefix="structura-experience-orb-") as temporary:
        directory = Path(temporary)
        classpath = InstalledClient(args.minecraft, "1.21.1", 3955).classpath(directory)
        javac, java = capture.tools("javac", "java")
        capture.run([javac, "-J-Xmx256m", "-J-XX:ActiveProcessorCount=2", "-cp", classpath, "-d", str(directory), str(source)], directory, "compile.log")
        capture.run([java, "-Xmx256m", "-XX:ActiveProcessorCount=2", "-Djava.awt.headless=true", "-cp", classpath, "dev.structura.tools.ExtractExperienceOrb"], directory, "capture.log")
        text = (capture.output / "capture.log").read_text().split("STRUCTURA_EXPERIENCE_ORB=", 1)[1]
        native, _ = json.JSONDecoder().raw_decode(text)
        if native["version"] != "1.21.1" or len(native["samples"]) != 360 or any(len(s["vertices"]) != 4 for s in native["samples"]):
            raise ValueError("Incomplete native experience-orb capture")
        native.update(client_sha256=capture.client_sha256, scope=scope)
        fixture = capture.output / "NativeExperienceOrb.json"
        fixture.write_text(json.dumps(native, separators=(",", ":"), sort_keys=True) + "\n")
        record["fixture_sha256"] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (capture.output / "provenance.json").write_text(json.dumps(record, indent=2) + "\n")
print(fixture)
