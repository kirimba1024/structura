import hashlib
import json
import os
import shutil
import subprocess
import time
import zipfile


BLOCK_CONNECTION_CLIENTS = {
    "1.20.4": (3700, "aa,ahi,cwq,cws,djh,hx,cte,ash,n"),
    "1.20.5": (3837, "aa,alh,dfa,dfc,dsd,iz,dbo,awp,l"),
    "1.21.1": (3955, "ab,akt,dfy,dga,dtc,jd,dcl,awe,l"),
}


class InstalledClient:
    def __init__(self, minecraft, version, data_version=None):
        self.path = minecraft / "versions" / version / (version + ".jar")
        metadata = json.loads(self.path.with_suffix(".json").read_text())
        data = self.path.read_bytes()
        if hashlib.sha1(data).hexdigest() != metadata["downloads"]["client"]["sha1"]:
            raise ValueError(f"The local Minecraft {version} client does not match its version metadata")
        if data_version is not None:
            with zipfile.ZipFile(self.path) as archive:
                if json.loads(archive.read("version.json"))["world_version"] != data_version:
                    raise ValueError(f"Wrong DataVersion: {self.path}")
        self.sha256 = hashlib.sha256(data).hexdigest()
        self.libraries = [minecraft / "libraries" / entry["downloads"]["artifact"]["path"]
                          for entry in metadata["libraries"] if "artifact" in entry.get("downloads", {})]

    def classpath(self, directory, resolve=False):
        paths = [self.path, *[path for path in self.libraries if path.is_file()]]
        return os.pathsep.join([str(directory), *[str(path.resolve() if resolve else path) for path in paths]])


def _logged_process(command, directory, log):
    started = time.monotonic()
    with log.open("w") as output:
        process = subprocess.Popen(command, cwd=directory, stdout=output, stderr=subprocess.STDOUT)
        code = process.wait()
    return process.pid, code, time.monotonic() - started


def run_profile(command, directory, log, records, failure="Local block connection profile extraction"):
    pid, code, _ = _logged_process(command, directory, log)
    records.append({"command": command, "pid": pid, "exit_code": code, "log": str(log)})
    if code:
        raise RuntimeError(f"{failure} failed; see {log}")
    return log.read_text()


class JavaCapture:
    version = "1.21.1"

    def __init__(self, minecraft, output, failure):
        client = InstalledClient(minecraft, self.version)
        self.client = client.path
        self.client_sha256 = client.sha256
        self.libraries = client.libraries
        self.output = output.resolve()
        self.output.mkdir(parents=True, exist_ok=False)
        self.processes = []
        self.failure = failure

    def prepare_classpath(self, directory):
        probe = directory / "client-probe.jar"
        with zipfile.ZipFile(self.client) as original, zipfile.ZipFile(probe, "w") as copied:
            for entry in original.infolist():
                if entry.filename.startswith("META-INF/") and entry.filename.upper().endswith((".SF", ".RSA", ".DSA", ".EC")):
                    continue
                copied.writestr(entry, original.read(entry))
        return os.pathsep.join(str(path) for path in [directory, probe, *self.libraries]
                               if path.is_file() or path == directory)

    def tools(self, *names):
        paths = [shutil.which(name) for name in names]
        if not all(paths):
            raise RuntimeError("Local Java 21+ with " + ", ".join(names) + " is required")
        return paths

    def run(self, command, directory, name):
        pid, code, seconds = _logged_process(command, directory, self.output / name)
        self.processes.append({"command": command, "cwd": str(directory), "pid": pid,
                               "exit_code": code, "seconds": seconds, "log": name})
        if code:
            raise RuntimeError(f"{self.failure} failed; see {self.output / name}")
