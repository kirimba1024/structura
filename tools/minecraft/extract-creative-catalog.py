import argparse
import hashlib
import json
import os
import platform
import re
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import zipfile


def profile(raw, version, digest):
    tabs = [{"id": tab["id"], "name": tab["label"], "icon": tab["icon"],
             "entries": list(dict.fromkeys(tab["entries"]))}
            for tab in raw["operator"] if tab["type"] == "CATEGORY" and tab["entries"]]
    search = next(tab for tab in raw["operator"] if tab["type"] == "SEARCH")
    return {"version": version, "clientSHA256": digest, "tabs": tabs,
            "search": list(dict.fromkeys(search["entries"])), "itemTints": raw["itemTints"], "blockItems": raw["blockItems"]}


def allowed(library):
    rules = library.get("rules", [])
    result = not rules
    system = {"Darwin": "osx", "Linux": "linux", "Windows": "windows"}.get(platform.system())
    for rule in rules:
        target = rule.get("os", {})
        if target.get("name", system) != system or target.get("arch") and not re.fullmatch(target["arch"], platform.machine()):
            continue
        if any(rule.get("features", {}).values()):
            continue
        result = rule.get("action") == "allow"
    return result


def main():
    parser = argparse.ArgumentParser(description="Extract exact Creative tabs and default item colors from an installed Minecraft client without opening Minecraft.")
    parser.add_argument("--client", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--minecraft", type=Path, default=Path.home() / "Library/Application Support/minecraft")
    parser.add_argument("--java", type=Path)
    parser.add_argument("--pack", type=Path, help="Also write a local resource pack carrying this profile catalog")
    args = parser.parse_args()
    client = args.client.resolve()
    with zipfile.ZipFile(client) as archive:
        version_data = json.loads(archive.read("version.json"))
        version = version_data["id"]
    if version not in {"1.21.1", "26.3"}:
        parser.error("The native extractor currently supports installed clients 1.21.1 and 26.3")
    metadata = json.loads(client.with_suffix(".json").read_text())
    data = client.read_bytes()
    expected = metadata.get("downloads", {}).get("client", {}).get("sha1")
    if expected and hashlib.sha1(data).hexdigest() != expected:
        raise ValueError("Installed Minecraft client checksum does not match its metadata")
    local_java = Path.home() / "Library/Java/JavaVirtualMachines/openjdk-25.0.2/Contents/Home/bin/java"
    java = args.java or (local_java if local_java.is_file() else Path(shutil.which("java") or "java"))
    source = Path(__file__).with_name("ExtractCreativeCatalog.java")
    libraries = [args.minecraft / "libraries" / item["downloads"]["artifact"]["path"]
                 for item in metadata["libraries"] if "artifact" in item.get("downloads", {}) and allowed(item)]
    missing = [str(path) for path in libraries if not path.is_file()]
    if missing:
        raise FileNotFoundError("Installed client libraries are missing; nothing was downloaded: " + ", ".join(missing[:3]))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    records = []
    with tempfile.TemporaryDirectory(prefix="creative-native-", dir=args.output.parent) as temporary:
        root = Path(temporary).resolve()
        classpath = os.pathsep.join(str(path) for path in [root, client, *libraries])
        commands = [("compile", [str(java.with_name("javac")), "-cp", classpath, "-d", str(root), str(source.resolve())]),
                    ("extract", [str(java), "-Xmx768m", "-Djava.awt.headless=true", "-cp", classpath,
                                 "dev.structura.tools.ExtractCreativeCatalog", str(client), str(root / "native.json"),
                                 "legacy" if version == "1.21.1" else "named"])]
        for name, command in commands:
            log = args.output.with_name(args.output.stem + "-" + name + ".log").resolve()
            started = time.monotonic()
            with log.open("w") as stream:
                process = subprocess.Popen(command, cwd=root, stdout=stream, stderr=subprocess.STDOUT)
                try:
                    code = process.wait(timeout=120)
                except subprocess.TimeoutExpired:
                    process.terminate()
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()
                    code = 124
            records.append({"command": command, "pid": process.pid, "exit_code": code,
                            "seconds": time.monotonic() - started, "log": str(log)})
            report = {"version": version, "client_sha256": hashlib.sha256(data).hexdigest(), "status": "running" if code == 0 else "failed",
                      "source_sha256": hashlib.sha256(source.read_bytes()).hexdigest(), "records": records,
                      "game_window_opened": False, "world_read": False, "downloaded": False}
            args.output.with_suffix(".run.json").write_text(json.dumps(report, indent=2) + "\n")
            if code:
                raise RuntimeError("Native Creative extraction failed; see " + str(log))
        result = profile(json.loads((root / "native.json").read_text()), version, hashlib.sha256(data).hexdigest())
    report["status"] = "passed"
    args.output.with_suffix(".run.json").write_text(json.dumps(report, indent=2) + "\n")
    args.output.write_text(json.dumps(result, ensure_ascii=False, separators=(",", ":")) + "\n")
    if args.pack:
        with zipfile.ZipFile(args.pack, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("structura/creative_catalog.json", args.output.read_bytes())
            archive.writestr("pack.mcmeta", json.dumps({"pack": {"pack_format": version_data["pack_version"]["resource"],
                                                                    "description": "Local Creative catalog " + version}}))
    print(version + ": " + str(len(result["tabs"])) + " native Creative tabs, " + str(len(result["search"])) + " resource IDs")


if __name__ == "__main__":
    main()
