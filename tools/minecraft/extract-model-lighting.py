import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tempfile

from client_probe import InstalledClient, run_profile

parser = argparse.ArgumentParser(description="Capture native partial-face lighting from the installed 1.21.1 client without a world, window or copied JAR")
parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
parser.add_argument("--output", type=Path, required=True)
parser.add_argument("--corners", action="store_true")
args = parser.parse_args()
client = InstalledClient(args.minecraft, "1.21.1", 3955)
output = args.output.resolve()
output.mkdir(parents=True, exist_ok=False)
sources = [Path(__file__).with_name(name).resolve() for name in ["ExtractBlockSupport.java", "ExtractModelLighting.java"]]
records = []
report = {"client_sha256": client.sha256, "source_sha256": {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}, "processes": records}
try:
    javac, java = [shutil.which(name) for name in ["javac", "java"]]
    if not javac or not java:
        raise RuntimeError("Installed Java 21+ with javac is required; nothing is downloaded")
    with tempfile.TemporaryDirectory(prefix="native-model-light-", dir=output.parent) as temporary:
        directory = Path(temporary)
        classpath = client.classpath(directory, resolve=True)
        run_profile([javac, "-J-Xmx256m", "-J-XX:ActiveProcessorCount=2", "-d", str(directory), *map(str, sources)], directory, output / "compile.log", records)
        mode = ["corners"] if args.corners else []
        text = run_profile([java, "-Xmx256m", "-XX:ActiveProcessorCount=2", "-Djava.awt.headless=true", "-cp", classpath,
                            "dev.structura.tools.ExtractModelLighting", *mode], directory, output / "capture.log", records)
        native, _ = json.JSONDecoder().raw_decode(text.split("MODEL_LIGHTING=", 1)[1])
        if native["minecraft"] != "1.21.1" or len(native["rows"]) != (84 if args.corners else 12):
            raise ValueError("Incomplete native model-light capture")
        native["client_sha256"] = client.sha256
        fixture = output / ("NativeZeroLightCorners1211.json" if args.corners else "NativeModelLighting1211.json")
        fixture.write_text(json.dumps(native, separators=(",", ":"), sort_keys=True) + "\n")
        report["fixture_sha256"] = hashlib.sha256(fixture.read_bytes()).hexdigest()
finally:
    (output / "provenance.json").write_text(json.dumps(report, indent=2) + "\n")
