import argparse
import gzip
import hashlib
import importlib.util
import json
import os
import tempfile
import zipfile
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description="Capture circuit topology from installed clients without downloads or a game launch")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-bin", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--fixtures", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    spec = importlib.util.spec_from_file_location("horizontal", Path(__file__).with_name("extract-horizontal-connections.py"))
    helper = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(helper)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    report = {"records": [], "inputs": {}, "game_or_server_started": False, "downloads": False, "world_read": False}
    profiles, fixtures = {}, {}
    exports = ["--add-exports", "java.base/jdk.internal.org.objectweb.asm=ALL-UNNAMED"]
    try:
        with tempfile.TemporaryDirectory(prefix="structura-circuit-shapes-") as temporary:
            folder = Path(temporary)
            source = Path(__file__).with_name("ExtractCircuitShapes.java").resolve()
            helper.run([str(args.java_bin / "javac"), *exports, "-d", str(folder), str(source)], folder, evidence / "compile.log", report["records"])
            for version, (data_version, classes) in helper.CONFIGS.items():
                jar = args.minecraft / "versions" / version / (version + ".jar")
                metadata = json.loads(jar.with_suffix(".json").read_text())
                raw = jar.read_bytes()
                assert hashlib.sha1(raw).hexdigest() == metadata["downloads"]["client"]["sha1"]
                with zipfile.ZipFile(jar) as archive:
                    assert json.loads(archive.read("version.json"))["world_version"] == data_version
                libraries = [args.minecraft / "libraries" / item["downloads"]["artifact"]["path"]
                             for item in metadata["libraries"] if "artifact" in item.get("downloads", {})]
                classpath = os.pathsep.join(map(str, [folder, jar, *[p for p in libraries if p.is_file()]]))
                output = helper.run([str(args.java_bin / "java"), *exports, "-Djava.awt.headless=true", "-cp", classpath,
                                     "dev.structura.tools.ExtractCircuitShapes", classes], folder, evidence / (version + ".log"), report["records"])
                def capture(marker):
                    return json.loads(next(line for line in output.splitlines() if line.startswith(marker + "=")).split("=", 1)[1])
                profiles[str(data_version)] = capture("CIRCUIT_PROFILE")
                fixtures[str(data_version)] = {"wire": capture("WIRE_CASES"), "rail": capture("RAIL_CASES"), "signal": capture("SIGNAL_CASES")}
                report["inputs"][version] = {"jar": str(jar), "sha256": hashlib.sha256(raw).hexdigest(), "states": profiles[str(data_version)]["states"],
                                             "wire_cases": len(fixtures[str(data_version)]["wire"]), "rail_cases": len(fixtures[str(data_version)]["rail"]["results"]) // 5,
                                             "signal_cases": len(fixtures[str(data_version)]["signal"])}
        for path, value in [(args.output, profiles), (args.fixtures, fixtures)]:
            result = gzip.compress(json.dumps(value, separators=(",", ":"), sort_keys=True).encode(), mtime=0)
            path.write_bytes(result)
            report[str(path)] = {"bytes": len(result), "sha256": hashlib.sha256(result).hexdigest()}
        report["status"] = "passed"
    finally:
        (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({key: report[key] for key in ["status", "inputs"]}))


if __name__ == "__main__":
    main()
