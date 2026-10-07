import argparse
import os
import shutil
import subprocess
import tempfile
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[1]


def run(args):
    output = args.output.resolve()
    if output.exists() and any(output.iterdir()):
        raise ValueError("Output directory must be new or empty")
    output.mkdir(parents=True, exist_ok=True)
    temporary = Path(tempfile.mkdtemp(prefix="structura-disk-full-"))
    image = temporary / "volume.sparseimage"
    mount = temporary / "mount"
    mount.mkdir()
    mounted = False
    try:
        with (output / "volume.log").open("w") as log:
            subprocess.run(["hdiutil", "create", "-size", "32m", "-fs", "HFS+", "-volname", "StructuraSaveTest",
                "-type", "SPARSE", "-o", str(image)], stdout=log, stderr=subprocess.STDOUT, check=True)
            subprocess.run(["hdiutil", "attach", str(image), "-mountpoint", str(mount), "-nobrowse"],
                stdout=log, stderr=subprocess.STDOUT, check=True)
        mounted = True
        environment = os.environ.copy()
        environment["TEST_RUNNER_STRUCTURA_DISK_FULL_VOLUME"] = str(mount)
        command = ["xcodebuild", "-quiet", "-project", str(PROJECT / "Structura.xcodeproj"), "-scheme", "Structura",
            "-destination", "platform=macOS,arch=arm64", "-configuration", args.configuration,
            "-derivedDataPath", str(args.derived.resolve()), "CODE_SIGNING_ALLOWED=NO", "ENABLE_TESTABILITY=YES",
            "-parallel-testing-enabled", "NO", "-only-testing:StructuraTests/DiskFullTests",
            "-resultBundlePath", str(output / "tests.xcresult"), "test"]
        with (output / "test.log").open("w") as log:
            result = subprocess.run(command, env=environment, stdout=log, stderr=subprocess.STDOUT)
        return result.returncode
    finally:
        if mounted:
            detached = subprocess.run(["hdiutil", "detach", str(mount)], capture_output=True, text=True)
            if detached.returncode != 0:
                raise RuntimeError("Unable to detach the test volume; preserved at " + str(temporary) + ": " + detached.stderr.strip())
        shutil.rmtree(temporary)


def main():
    parser = argparse.ArgumentParser(description="Verify Save and recovery with real ENOSPC on a disposable 32 MiB volume, without a window")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--derived", type=Path, default=Path("/tmp/structura-debug"))
    parser.add_argument("--configuration", choices=["Debug", "Release"], default="Debug")
    args = parser.parse_args()
    try:
        return run(args)
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        parser.exit(1, str(error) + "\n")


if __name__ == "__main__":
    raise SystemExit(main())
