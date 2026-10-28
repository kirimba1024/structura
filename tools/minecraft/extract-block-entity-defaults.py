import argparse
import base64
import gzip
import hashlib
import json
import os
import struct
import subprocess
import tempfile
import zipfile
from pathlib import Path

CONFIGS = {
    "1.20.4": (3700, "aa,ahi,dgx,cwq,djh,hx,sn,dgv,none"),
    "1.20.5": (3837, "aa,alh,dpk,dfa,dsd,iz,us,dpi,jk$a,lp,aw,jw,jv"),
    "1.21.1": (3955, "ab,akt,dqj,dfy,dtc,jd,ub,dqh,jo$a,lt,aA,ka,jz"),
}


def run(command, directory, log, records):
    with log.open("w") as output:
        process = subprocess.Popen(command, cwd=directory, stdout=output, stderr=subprocess.STDOUT)
        code = process.wait()
    records.append({"command": command, "pid": process.pid, "exit_code": code, "log": str(log)})
    if code:
        raise RuntimeError(f"Local metadata extraction failed; see {log}")
    return log.read_text()


def main():
    parser = argparse.ArgumentParser(description="Extract exact typed block data defaults from installed Java clients; no downloads or game launch")
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java-bin", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    report = {"records": [], "inputs": {}, "profiles": {}, "game_or_server_started": False, "world_read": False}
    payload = b"\x0a\x00\x00"
    manifests = {}
    try:
        with tempfile.TemporaryDirectory(prefix="structura-block-data-") as temporary:
            directory = Path(temporary)
            source = Path(__file__).with_name("ExtractBlockEntityDefaults.java").resolve()
            run([str(args.java_bin.resolve() / "javac"), "-d", str(directory), str(source)], directory,
                evidence / "compile.log", report["records"])
            for version, (data_version, classes) in CONFIGS.items():
                jar = args.minecraft / "versions" / version / (version + ".jar")
                metadata = json.loads(jar.with_suffix(".json").read_text())
                raw = jar.read_bytes()
                if hashlib.sha1(raw).hexdigest() != metadata["downloads"]["client"]["sha1"]:
                    raise ValueError(f"Client bytes do not match installed metadata: {jar}")
                with zipfile.ZipFile(jar) as archive:
                    if json.loads(archive.read("version.json"))["world_version"] != data_version:
                        raise ValueError(f"Wrong DataVersion: {jar}")
                report["inputs"][version] = {"jar": str(jar.resolve()), "sha256": hashlib.sha256(raw).hexdigest()}
                libraries = [args.minecraft / "libraries" / item["downloads"]["artifact"]["path"]
                             for item in metadata["libraries"] if "artifact" in item.get("downloads", {})]
                classpath = os.pathsep.join(map(str, [directory, jar.resolve(), *[p.resolve() for p in libraries if p.is_file()]]))
                text = run([str(args.java_bin.resolve() / "java"), "-Djava.awt.headless=true", "-cp", classpath,
                            "dev.structura.tools.ExtractBlockEntityDefaults", classes], directory,
                           evidence / (version + ".log"), report["records"])
                markers = dict(line.split("=", 1) for line in text.splitlines()
                               if line.startswith(("BLOCK_ENTITIES=", "DEFAULT_CHECKS=", "PROFILE_NBT=")))
                checks = json.loads(markers["DEFAULT_CHECKS"])
                invalid = [r for r in checks if r.get("error") or
                           (r.get("transient") and r["block"] != "minecraft:moving_piston") or
                           (not r.get("transient") and not r.get("factory_roundtrip"))]
                if invalid:
                    raise ValueError(f"Unverified client defaults: {[r['block'] for r in invalid]}")
                binary = base64.b64decode(markers["PROFILE_NBT"], validate=True)
                if not binary.startswith(b"\x0a\x00\x00") or not binary.endswith(b"\x00"):
                    raise ValueError("Client profile is not a root compound")
                key = str(data_version).encode()
                payload += b"\x0a" + struct.pack(">H", len(key)) + key + binary[3:]
                manifests[str(data_version)] = json.loads(markers["BLOCK_ENTITIES"])
                (evidence / (version + "-checks.json")).write_text(json.dumps(checks, indent=2) + "\n")
                report["profiles"][version] = {"blocks": len(checks), "creatable": sum(not r.get("transient", False) for r in checks),
                                               "states": sum(r.get("variants_checked", 0) for r in checks)}
        payload += b"\x00"
        result = gzip.compress(payload, mtime=0)
        args.output.write_bytes(result)
        (evidence / "java-block-entities.json").write_text(json.dumps(manifests, indent=2, sort_keys=True) + "\n")
        report.update({"status": "passed", "output": str(args.output.resolve()), "bytes": len(result), "sha256": hashlib.sha256(result).hexdigest()})
    finally:
        (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({k: report[k] for k in ["status", "profiles", "bytes", "sha256"]}))


if __name__ == "__main__":
    main()
