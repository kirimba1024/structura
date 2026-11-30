import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import stat
from urllib.parse import quote
import zipfile


ROOT = Path(__file__).resolve().parents[1]
TEXT_SUFFIXES = {".json", ".log", ".txt", ".stderr", ".md", ".csv", ".tsv", ".py", ".sh", ".swift", ".patch", ".snbt"}
TEXT_LIMIT = 16 << 20
HOME_PATTERNS = [
    re.compile(r"/(?:Users|home)/[^/\s\"'<>:;\\]+"),
    re.compile(r"\\/(?:Users|home)\\/[^/\s\"'<>:;\\]+"),
    re.compile(r"%2f(?:Users|home)%2f(?:(?!%2f)[^\s\"'<>:;])+", re.IGNORECASE),
    re.compile(r"/(?:private/)?var/folders/[^/\s]+/[^/\s]+/[TC0](?=/)"),
    re.compile(r"/(?:private/)?tmp/claude-\d+/-Users-[^/\s\"'<>:;\\]+"),
]
DEVICE_ID = re.compile(r"\b[0-9a-f]{8}-[0-9a-f]{16}\b", re.IGNORECASE)


def redact(text):
    count = 0
    for prefix in (str(ROOT), str(ROOT).replace("/", r"\/"), quote(str(ROOT), safe="")):
        count += text.count(prefix)
        text = text.replace(prefix, "<PROJECT>")
    for pattern in HOME_PATTERNS:
        text, matches = pattern.subn("<LOCAL>", text)
        count += matches
    text, matches = DEVICE_ID.subn("<DEVICE>", text)
    return text, count + matches


def public_name(name):
    path = PurePosixPath(name)
    if path.is_absolute() or ".." in path.parts or "\\" in name or ":" in name:
        raise ValueError("Evidence entry must have a relative path")
    return redact(name)[0]


def public_text(name, data):
    if PurePosixPath(name).suffix.lower() not in TEXT_SUFFIXES:
        return None, "Attachment requires separate review"
    if len(data) > TEXT_LIMIT:
        return None, "Text exceeds export limit"
    try:
        value = data.decode("utf-8")
    except UnicodeDecodeError:
        return None, "Attachment is not UTF-8 text"
    if "\0" in value:
        return None, "Attachment contains binary data"
    text, count = redact(value)
    return (text.encode("utf-8"), count), None


def digest(data):
    return hashlib.sha256(data).hexdigest()


def export_archive(source, destination):
    omitted, redactions, names = [], 0, set()
    with zipfile.ZipFile(source) as original, zipfile.ZipFile(destination, "x", compression=zipfile.ZIP_DEFLATED) as exported:
        for item in original.infolist():
            if item.is_dir():
                continue
            name = public_name(item.filename)
            if name in names:
                raise ValueError("Duplicate evidence entry after redaction")
            names.add(name)
            mode = item.external_attr >> 16
            if stat.S_ISLNK(mode):
                omitted.append({"path": name, "reason": "Symbolic link"})
                continue
            if item.file_size > TEXT_LIMIT:
                omitted.append({"path": name, "reason": "Attachment exceeds export limit"})
                continue
            if PurePosixPath(name).suffix.lower() not in TEXT_SUFFIXES:
                omitted.append({"path": name, "reason": "Attachment requires separate review"})
                continue
            result, reason = public_text(name, original.read(item))
            if reason:
                omitted.append({"path": name, "reason": reason})
                continue
            data, count = result
            redactions += count
            info = zipfile.ZipInfo(name)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = (stat.S_IFREG | 0o644) << 16
            exported.writestr(info, data)
    return redactions, omitted


def export_evidence(source, output):
    source, output = Path(source).resolve(), Path(output).resolve()
    if not source.is_dir() or output == source or output.is_relative_to(source):
        raise ValueError("Choose an evidence directory and a separate new output directory")
    entries = sorted(source.iterdir())
    output.mkdir(parents=True, exist_ok=False)
    manifest = {"schema": 1, "scope": "Local paths redacted in UTF-8 text; other attachments omitted for separate review.",
                "originals_modified": False, "files": [], "omitted": []}
    for path in entries:
        name = public_name(path.name)
        if path.is_symlink() or not path.is_file():
            manifest["omitted"].append({"path": name, "reason": "Not a regular evidence file"})
            continue
        original = path.read_bytes()
        destination = output / name
        omitted = []
        if path.suffix.lower() == ".zip":
            redactions, omitted = export_archive(path, destination)
        else:
            result, reason = public_text(name, original)
            if reason:
                manifest["omitted"].append({"path": name, "reason": reason})
                continue
            data, redactions = result
            destination.write_bytes(data)
        manifest["files"].append({"path": name, "source_sha256": digest(original), "export_sha256": digest(destination.read_bytes()),
                                  "redactions": redactions, "omitted_members": omitted})
    (output / "export-manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return manifest


def main():
    parser = argparse.ArgumentParser(description="Export evidence text with local paths redacted; preserve the originals.")
    parser.add_argument("--source", type=Path, default=ROOT / "measurements")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        manifest = export_evidence(args.source, args.output)
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        parser.exit(1, f"Evidence export failed: {error}\n")
    print(json.dumps({"files": len(manifest["files"]), "redactions": sum(item["redactions"] for item in manifest["files"]),
                      "omitted": len(manifest["omitted"]) + sum(len(item["omitted_members"]) for item in manifest["files"]),
                      "manifest": str(args.output / "export-manifest.json")}))


if __name__ == "__main__":
    main()
