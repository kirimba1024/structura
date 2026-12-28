import argparse
from pathlib import Path, PurePosixPath
import re
import subprocess

from export_evidence import DEVICE_ID, HOME_PATTERNS


LIMIT = 512 * 1024
PRIVATE_CREDENTIAL = re.compile(
    rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----|\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{70,})"
)
CODE_SUFFIXES = {".swift", ".metal", ".py", ".sh", ".c", ".cpp", ".h", ".m", ".mm", ".js", ".ts"}
KNOWN_INPUTS = {
    "Modules/Engine/Assets/Sources/ObjectModels.json": 8 * 1024 * 1024,
    "Modules/Engine/Formats/Sources/JavaHistorical.json.gz": 1024 * 1024,
    "Modules/Engine/Meshing/Tests/Fixtures/NativeCamelPoses.json": 2 * 1024 * 1024,
    "Modules/UI/PixelUI/Artwork/tool-jigsaw.png": 838_812,
}


def is_private_path(name):
    path = PurePosixPath(name.lower())
    return (
        any(part in {"log", "logs"} or part.endswith((".xcresult", ".trace")) for part in path.parts[:-1])
        or path.name.endswith((".log", ".out", ".stdout", ".stderr", ".crash", ".ips", ".xcactivitylog", ".xcresult", ".trace"))
        or ".log." in path.name
        or path.name in {"actions.jsonl", "performance.json"}
        or path.match("actions.*.jsonl")
        or path.name == ".env"
        or path.match(".env.*") and path.name not in {".env.example", ".env.sample"}
        or path.suffix in {".p8", ".p12", ".pfx", ".mobileprovision", ".pem", ".key"}
        or path.name in {"id_rsa", "id_ed25519", "id_ecdsa"}
        or name.startswith("docs/recovery/") and path.name in {"security-launch-items.json", "codesign-verified-unsandboxed.json", "processes.json"}
        or name == "docs/research/i_ask.txt"
        or path.match("measurements/git-signatures-before-*.json")
        or path.match("measurements/git-commit-map-*.tsv")
        or path.match("measurements/*-raw.zip")
    )


def check(root, revision=None):
    root = Path(root)
    diff = ["git", "diff-tree", "--root", "--no-commit-id", "-r", "--name-only", "--diff-filter=ACMR", "-z", revision] if revision else ["git", "diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z"]
    names = [value.decode() for value in subprocess.check_output(diff, cwd=root).split(b"\0") if value]
    problems = []
    for name in names:
        if is_private_path(name):
            problems.append(name + ": keep private files and raw diagnostics local; commit a redacted summary instead")
            continue
        key = revision + ":" + name if revision else ":" + name
        kind = subprocess.check_output(["git", "cat-file", "-t", key], cwd=root, text=True).strip()
        if kind != "blob":
            continue
        size = int(subprocess.check_output(["git", "cat-file", "-s", key], cwd=root, text=True))
        if name.startswith("docs/") and Path(name).suffix.lower() in CODE_SUFFIXES:
            problems.append(name + ": keep executable code in its module or tools; Git preserves historical harnesses")
        elif name.startswith(("measurements/", "docs/")) and Path(name).suffix.lower() == ".zip":
            problems.append(name + ": generated archives do not belong in Git; preserve the useful compact result")
        elif size > KNOWN_INPUTS.get(name, LIMIT):
            problems.append(f"{name}: {size:,} bytes exceeds its limit; keep a smaller result or document a necessary input in KNOWN_INPUTS")
        else:
            data = subprocess.check_output(["git", "cat-file", "blob", key], cwd=root)
            if PRIVATE_CREDENTIAL.search(data):
                problems.append(name + ": remove the private key or GitHub token before committing")
            report = name.startswith(("docs/", "measurements/", "Modules/UI/PixelUI/Artwork/"))
            extension = Path(name).suffix.lower()
            if extension != ".md" and not (report and extension in {".json", ".txt", ".patch", ".diff", ".tsv", ".csv"}):
                continue
            text = data.decode("utf-8", errors="replace")
            if DEVICE_ID.search(text) or any(pattern.search(text) for pattern in HOME_PATTERNS):
                problems.append(name + ": remove local paths and device identifiers before committing the report")
    return problems


def main():
    parser = argparse.ArgumentParser(description="Reject private files, local paths in reports and oversized artifacts.")
    parser.add_argument("--revision")
    args = parser.parse_args()
    problems = check(Path(__file__).resolve().parents[1], args.revision)
    for problem in problems:
        print(problem)
    if not problems:
        print("Repository artifact budget passed")
    return int(bool(problems))


if __name__ == "__main__":
    raise SystemExit(main())
