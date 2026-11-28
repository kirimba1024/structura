import hashlib
import os
from pathlib import Path
import plistlib
import re
import subprocess
from dev_runs import require_storage_budget


def product_paths(xctestrun):
    try:
        with xctestrun.open("rb") as stream:
            plist = plistlib.load(stream)
    except plistlib.InvalidFileException as error:
        raise ValueError(f"Invalid XCTest run descriptor {xctestrun}") from error
    if "StructuraTests" in plist:
        targets = [plist["StructuraTests"]]
    else:
        targets = [target for configuration in plist.get("TestConfigurations", []) for target in configuration["TestTargets"]
                   if target.get("BlueprintName") == "StructuraTests" and target.get("IsEnabled", True)]
    if len(targets) != 1:
        raise ValueError("Expected one runnable StructuraTests target")
    target = targets[0]
    if (target.get("IsUITestBundle") or target.get("IsAppHostedTestBundle")
            or target.get("TestHostPath") != "__PLATFORMS__/MacOSX.platform/Developer/Library/Xcode/Agents/xctest"):
        raise ValueError("Expected an offscreen XCTest target without an application host")
    paths = {Path(xctestrun.name)}
    for entry in [target["TestBundlePath"], *target["DependentProductPaths"]]:
        if not entry.startswith("__TESTROOT__/Release/"):
            raise ValueError("Release product lies outside the XCTest products directory")
        relative = Path(entry.removeprefix("__TESTROOT__/"))
        path = xctestrun.parent / relative
        if ".." in relative.parts or not path.is_dir() or path.is_symlink():
            raise ValueError(f"Cannot use Release product {path}")
        paths.add(relative)
    frameworks = Path("Release/PackageFrameworks")
    if (xctestrun.parent / frameworks).is_dir():
        paths.add(frameworks)
    return sorted(paths)


def products_digest(directory, entries=None):
    digest = hashlib.sha256()
    for path in sorted(directory.rglob("*") if entries is None else entries):
        name = str(path.relative_to(directory)).encode()
        if path.is_symlink():
            if not path.resolve(strict=True).is_relative_to(directory):
                raise ValueError(f"Product link escapes the captured directory at {path}")
            digest.update(b"link\0" + name + b"\0" + os.fsencode(os.readlink(path)) + b"\0")
        elif path.is_file():
            content = hashlib.sha256()
            with path.open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    content.update(block)
            digest.update(b"file\0" + name + b"\0" + content.digest())
    return digest.hexdigest()


def export_products(project, derived, destination):
    source = derived / "Build/Products"
    matching = sorted(source.glob("StructuraPerformance_macosx*-arm64.xctestrun"))
    if len(matching) != 1:
        raise ValueError("Expected one StructuraPerformance xctestrun from the Release build")
    xctestrun = matching[0]
    relatives = product_paths(xctestrun)
    entries = set()
    for relative in relatives:
        path = source / relative
        entries.add(path)
        entries.update(path.rglob("*"))
    capture_bytes = sum(path.stat().st_size for path in entries if not path.is_symlink() and path.is_file())
    budget = require_storage_budget(project)
    captured_inside_build = destination.is_relative_to(project / "build")
    if (budget["free_bytes"] - capture_bytes < budget["minimum_free_bytes"] or
            captured_inside_build and budget["build_bytes"] + capture_bytes > budget["maximum_build_bytes"]):
        raise ValueError("Storage budget cannot accommodate the captured Release products")
    expected = products_digest(source, entries)
    for relative in relatives:
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["/bin/cp", "-cRP", str(source / relative), str(target)], check=True)
    if products_digest(destination) != expected or products_digest(source, entries) != expected:
        raise ValueError("Release products changed during capture")
    product_paths(destination / xctestrun.name)
    return xctestrun.name, expected


def valid_digest(value):
    return isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}", value) is not None


def verify_products(root, artifact):
    products = (root / "products").resolve(strict=True)
    filename = artifact["xctestrun"]
    if Path(filename).name != filename or not filename.endswith(".xctestrun"):
        raise ValueError("Invalid captured xctestrun filename")
    xctestrun = products / filename
    if products_digest(products) != artifact["products_sha256"]:
        raise ValueError(f"Captured Release products changed in {root}")
    product_paths(xctestrun)
    return xctestrun
