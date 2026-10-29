import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description="Capture Minecraft 1.21.1 render contracts from an existing local client without a window or downloads")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-home", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    jar = args.minecraft / "versions/1.21.1/1.21.1.jar"
    metadata = json.loads(jar.with_suffix(".json").read_text())
    checksum = hashlib.sha1(jar.read_bytes()).hexdigest()
    expected = "30c73b1c5da787909b2f73340419fdf13b9def88"
    if checksum != expected or metadata["downloads"]["client"]["sha1"] != expected:
        raise ValueError("The capture requires the verified Minecraft Java 1.21.1 client")
    java = args.java_home.resolve() / "bin/java"
    javac = args.java_home.resolve() / "bin/javac"
    if not java.is_file() or not javac.is_file():
        raise ValueError("Choose an existing JDK 21 or newer with java and javac")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    classes = output / "classes"
    classes.mkdir()
    sources = [Path(__file__).with_name(name) for name in ["InspectRenderContracts.java", "InspectFaceSemantics.java"]]
    libraries = [args.minecraft / "libraries" / entry["downloads"]["artifact"]["path"]
                 for entry in metadata["libraries"] if "artifact" in entry.get("downloads", {})]
    classpath = os.pathsep.join(str(path.resolve()) for path in [classes, jar, *libraries] if path.is_file() or path == classes)
    record = {"started_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "client": str(jar.resolve()),
              "client_sha1": checksum, "sources": {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in sources}, "commands": []}

    def run(command, name):
        log = output / (name + ".log")
        started = time.monotonic()
        with log.open("w") as stream:
            process = subprocess.Popen(command, cwd=output, stdout=stream, stderr=subprocess.STDOUT)
            result = process.wait()
        record["commands"].append({"command": command, "pid": process.pid, "log": str(log), "exit_code": result,
                                   "seconds": time.monotonic() - started})
        (output / "run.json").write_text(json.dumps(record, indent=2) + "\n")
        if result:
            raise RuntimeError(f"{name} failed; see {log}")
        return log.read_text()

    run([str(javac), "-d", str(classes), *map(str, sources)], "compile")
    for name, key in [("InspectRenderContracts", "blocks"), ("InspectFaceSemantics", "crystal_render_type")]:
        content = run([str(java), "-Djava.awt.headless=true", "-cp", classpath, "dev.structura.tools." + name], name)
        marker = '{"' + key + '":'
        start = content.find(marker)
        if start < 0:
            raise ValueError(f"{name} did not emit its expected JSON record")
        value, _ = json.JSONDecoder().raw_decode(content[start:])
        (output / (name + ".json")).write_text(json.dumps(value, indent=2) + "\n")
    print(output)


if __name__ == "__main__":
    main()
