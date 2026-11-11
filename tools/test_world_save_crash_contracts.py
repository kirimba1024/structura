import copy
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
import zlib

import world_contracts as nbt
import world_save_crash_contracts as crashes


class SaveCrashReaderTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source, self.complete, self.actual = (self.root / name for name in ["source", "complete", "actual"])
        nbt.fixture(self.source, 3955, 2)
        nbt.fixture(self.complete, 3955, 2, edited=True)
        shutil.copytree(self.source, self.actual)
        self.before = crashes.public_snapshot(self.source)
        self.after = crashes.public_snapshot(self.complete)

    def test_whole_publications_and_per_file_partial_save_are_accepted(self):
        for world in [self.source, self.complete, self.actual]:
            crashes.verify_publication(world, self.before, self.after)
        relative = "region/r.-1.-1.mca"
        shutil.copyfile(self.complete / relative, self.actual / relative)
        crashes.verify_publication(self.actual, self.before, self.after)

    def test_changed_protected_nbt_is_rejected(self):
        roots = copy.deepcopy(self.before[0]["region/r.-1.-1.mca"])
        roots[(-1, -1)]["example:root"][1]["long"] = 4, 42
        nbt.write_regions(self.actual, "region", roots, 2)
        with self.assertRaisesRegex(AssertionError, "Partial or changed NBT"):
            crashes.verify_publication(self.actual, self.before, self.after)

    def test_truncated_region_is_rejected(self):
        (self.actual / "region/r.-1.-1.mca").write_bytes(bytes(5))
        with self.assertRaisesRegex(AssertionError, "Incomplete region"):
            crashes.public_snapshot(self.actual)

    def test_external_reference_requires_its_own_compatible_payload(self):
        path = self.actual / "region/r.-1.-1.mca"
        data = bytearray(path.read_bytes())
        sector = int.from_bytes(data[4092:4095], "big")
        original = nbt.encode(nbt.chunk(self.actual, "region", (-1, -1))[0])
        data[sector * 4096:sector * 4096 + 5] = b"\0\0\0\1\x82"
        path.write_bytes(data)
        external = self.actual / "region/c.-1.-1.mcc"
        with self.assertRaises(FileNotFoundError):
            crashes.public_snapshot(self.actual)
        external.write_bytes(zlib.compress(original))
        crashes.public_snapshot(self.actual)
        external.write_bytes(original)
        with self.assertRaises(zlib.error):
            crashes.public_snapshot(self.actual)

    def test_complete_external_chunk_can_precede_its_region_light_update(self):
        source, complete, actual = (self.root / name for name in ["external-source", "external-complete", "external-actual"])
        crashes.fixture(source, "external")
        shutil.copytree(source, complete)
        before = crashes.public_snapshot(source)
        roots = copy.deepcopy(before[0]["region/r.-1.-1.mca"])
        target = (-1, -1)
        saved = copy.deepcopy(roots[target])
        saved["example:root"][1]["long"] = 4, 42
        roots[target].pop("example:external")
        roots[(-2, -1)] = nbt.without_saved_light(roots[(-2, -1)])
        nbt.write_regions(complete, "region", roots, 2)
        path = complete / "region/r.-1.-1.mca"
        data = bytearray(path.read_bytes())
        sector = int.from_bytes(data[4092:4095], "big")
        data[sector * 4096:sector * 4096 + 5] = b"\0\0\0\1\x83"
        path.write_bytes(data)
        relative = "region/c.-1.-1.mcc"
        (complete / relative).write_bytes(nbt.encode(saved))
        after = crashes.public_snapshot(complete)
        shutil.copytree(source, actual)
        shutil.copyfile(complete / relative, actual / relative)
        with self.assertRaisesRegex(AssertionError, "Partial or changed NBT"):
            crashes.verify_publication(actual, before, after)
        external = crashes.external_records(source, before[0])
        crashes.verify_publication(actual, before, after, external_chunks=external)
        saved["example:root"][1]["long"] = 4, 43
        (actual / relative).write_bytes(nbt.encode(saved))
        with self.assertRaisesRegex(AssertionError, "Partial or changed NBT"):
            crashes.verify_publication(actual, before, after, external_chunks=external)

    def test_a_mixed_entities_directory_is_rejected_only_for_atomic_exchange(self):
        source = self.root / "cycle"
        crashes.fixture(source, "cycle")
        complete = self.root / "cycle-complete"
        shutil.copytree(source, complete)
        before = crashes.public_snapshot(source)
        roots = {address: copy.deepcopy(root) for name, entries in before[0].items() if name.startswith("entities/") for address, root in entries.items()}
        first, second = roots[(-1, -1)]["Entities"][1][1][0], roots[(0, -1)]["Entities"][1][1][0]
        roots[(-1, -1)]["Entities"] = 9, (10, [crashes.translated(second, [-16, 0, 0])])
        roots[(0, -1)]["Entities"] = 9, (10, [crashes.translated(first, [16, 0, 0])])
        nbt.write_regions(complete, "entities", roots, 2)
        after = crashes.public_snapshot(complete)
        actual = self.root / "cycle-actual"
        shutil.copytree(source, actual)
        relative = "entities/r.-1.-1.mca"
        shutil.copyfile(complete / relative, actual / relative)
        crashes.verify_publication(actual, before, after)
        with self.assertRaisesRegex(AssertionError, "mixed publication"):
            crashes.verify_publication(actual, before, after, atomic_entities=True)

    def test_terminating_the_harness_reaps_its_stopped_child(self):
        folder = self.root / "cancel"
        folder.mkdir()
        producer = "\n".join([
            "import json,os,signal,sys", "from pathlib import Path", "report=Path(sys.argv[-2])",
            "temporary=report.with_suffix('.tmp')", "temporary.write_text(json.dumps({'pid':os.getpid(),'target':'fixture','after':False}))",
            "temporary.replace(report)", "os.kill(os.getpid(),signal.SIGSTOP)"])
        controller = "\n".join(["import os,signal,sys", "from pathlib import Path", "from world_save_crash_contracts import interrupt",
            "waitpid=os.waitpid", "def hold_stopped_child(pid,options):", "    result=waitpid(pid,options)",
            "    if options == os.WUNTRACED:", "        Path(sys.argv[1],'controller-ready').touch()",
            "        while True: signal.pause()", "    return result", "os.waitpid=hold_stopped_child",
            "interrupt([sys.executable,'-c',sys.argv[2]],Path(sys.argv[1]),'fixture',False)"])
        child_pid = None
        with subprocess.Popen([sys.executable, "-B", "-c", controller, str(folder), producer], cwd=Path(__file__).parent,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as parent:
            try:
                deadline = time.monotonic() + 5
                while not (folder / "controller-ready").exists():
                    if parent.poll() is not None or time.monotonic() >= deadline:
                        self.fail("The cancellation fixture did not publish its checkpoint")
                    time.sleep(0.01)
                child_pid = json.loads((folder / "checkpoint.json").read_text())["pid"]
                parent.terminate()
                parent.communicate(timeout=5)
                self.assertEqual(parent.returncode,128 + signal.SIGTERM)
                self.assertEqual(json.loads((folder / "command.json").read_text())["exit_code"],-signal.SIGKILL)
                with self.assertRaises(ProcessLookupError):
                    os.kill(child_pid,0)
                child_pid = None
            finally:
                if parent.poll() is None:
                    parent.kill()
                    parent.wait(timeout=5)
                if child_pid is not None:
                    try:
                        os.kill(child_pid,signal.SIGKILL)
                    except ProcessLookupError:
                        pass


if __name__ == "__main__":
    unittest.main()
