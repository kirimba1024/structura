import argparse
import hashlib
import json
from pathlib import Path
import re
import tempfile

from client_probe import InstalledClient, run_profile


def mappings(path):
    classes = {}
    current = None
    for line in path.read_text().splitlines():
        match = re.fullmatch(r"([^ #]+) -> ([^:]+):", line)
        if match:
            name, obfuscated = match.groups()
            current = None
            if name.startswith(("net.minecraft.client.animation.", "net.minecraft.client.model.")):
                current = {"class": obfuscated, "fields": {}, "methods": {}}
                classes[name] = current
        elif current is not None and " -> " in line:
            source, target = line.strip().split(" -> ")
            if "(" in source:
                name, parameters = source.split("(", 1)
                count = 0 if parameters.startswith(")") else parameters.split(")", 1)[0].count(",") + 1
                current["methods"][name.split()[-1].split(":")[-1] + "#" + str(count)] = target
            else:
                current["fields"][source.split()[-1]] = target
    return classes


def main():
    parser = argparse.ArgumentParser(description="Extract native Java 1.21.1 creature clips and independent JVM samples")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--mappings", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    client = InstalledClient(args.minecraft, "1.21.1", 3955)
    metadata = json.loads(client.path.with_suffix(".json").read_text())
    mapping_sha1 = hashlib.sha1(args.mappings.read_bytes()).hexdigest()
    if mapping_sha1 != metadata["downloads"]["client_mappings"]["sha1"]:
        raise ValueError("The mappings do not match the installed Minecraft 1.21.1 client")
    source = Path(__file__).with_name("ExtractEntityAnimations.java").resolve()
    locomotion = source.with_name("ExtractEntityLocomotion.java")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    records = []
    try:
        with tempfile.TemporaryDirectory(prefix="structura-animation-") as temporary:
            directory = Path(temporary)
            specification = directory / "classes.json"
            specification.write_text(json.dumps(mappings(args.mappings)))
            classpath = client.classpath(directory)
            run_profile(["javac", "-J-Xmx256m", "-cp", classpath, "-d", str(directory), str(source), str(locomotion)], directory,
                        output / "compile.log", records, "Native animation extraction")
            text = run_profile(["java", "-Xmx256m", "-XX:ActiveProcessorCount=2", "-cp", classpath,
                                "dev.structura.tools.ExtractEntityAnimations", str(specification)], directory,
                               output / "capture.log", records, "Native animation extraction")
            result, _ = json.JSONDecoder().raw_decode(text.split("STRUCTURA_ANIMATIONS=", 1)[1])
            text = run_profile(["java", "-Xmx256m", "-XX:ActiveProcessorCount=2", "-cp", classpath,
                                "dev.structura.tools.ExtractEntityLocomotion", str(specification)], directory,
                               output / "locomotion.log", records, "Native locomotion extraction")
            movement, _ = json.JSONDecoder().raw_decode(text.split("STRUCTURA_LOCOMOTION=", 1)[1])
        provenance = {"version": "1.21.1", "client_sha256": client.sha256, "mapping_sha1": mapping_sha1,
                      "source_sha256": hashlib.sha256(source.read_bytes()).hexdigest()}
        catalog = dict(provenance, clips=result["clips"])
        fixture = dict(provenance, samples=result["samples"])
        movement.update(provenance, source_sha256=hashlib.sha256(locomotion.read_bytes()).hexdigest())
        for name, data in [("EntityAnimations.json", catalog), ("NativeEntityAnimations.json", fixture), ("NativeEntityLocomotion.json", movement)]:
            (output / name).write_text(json.dumps(data, separators=(",", ":"), sort_keys=True) + "\n")
        print(json.dumps({"clips": {kind: len(clips) for kind, clips in catalog["clips"].items()},
                          "samples": len(fixture["samples"]),
                          "bytes": {name: (output / name).stat().st_size for name in
                                    ["EntityAnimations.json", "NativeEntityAnimations.json", "NativeEntityLocomotion.json"]}}))
    finally:
        (output / "processes.json").write_text(json.dumps(records, indent=2) + "\n")


if __name__ == "__main__":
    main()
