import importlib.util
import json
import os
import signal
import sys
import tempfile
import unittest
from pathlib import Path


spec = importlib.util.spec_from_file_location("save_crash", Path(__file__).with_name("save-crash.py"))
save_crash = importlib.util.module_from_spec(spec)
spec.loader.exec_module(save_crash)


class InterruptionDriverTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.case = Path(self.temporary.name)
        (self.case / "case.json").write_text(json.dumps({"phase": "prepared"}))
        self.log = self.case / "writer.log"

    def testRecognizesTheWriterThatKilledItselfAtTheCheckpoint(self):
        script = "import json,os,signal,sys; from pathlib import Path; Path(sys.argv[1]).write_text(json.dumps({'pid':os.getpid(),'phase':'prepared','signal':'SIGKILL'})); os.kill(os.getpid(),signal.SIGKILL)"
        result = save_crash.interrupt([sys.executable, "-c", script, str(self.case / "ready.json")],
            os.environ.copy(), self.case, self.log, 5)
        self.assertEqual(result["writer_exit_code"], -signal.SIGKILL)
        self.assertEqual(result["checkpoint"], "prepared")
        self.assertNotEqual(result["pid"], os.getpid())

    def testAWriterThatReturnsSuccessDoesNotPass(self):
        script = "import json,os,sys,time; from pathlib import Path; Path(sys.argv[1]).write_text(json.dumps({'pid':os.getpid(),'phase':'prepared','signal':'SIGKILL'})); time.sleep(0.2)"
        with self.assertRaisesRegex(RuntimeError, "unexpectedly reported success"):
            save_crash.interrupt([sys.executable, "-c", script, str(self.case / "ready.json")],
                os.environ.copy(), self.case, self.log, 5)

    def testEarlyFailureIsNotAcceptedAsAnInterruption(self):
        with self.assertRaisesRegex(RuntimeError, "before the requested checkpoint"):
            save_crash.interrupt([sys.executable, "-c", "raise SystemExit(7)"],
                os.environ.copy(), self.case, self.log, 5)

    def testTimeoutCleansUpTheWaitingBuild(self):
        with self.assertRaisesRegex(RuntimeError, "did not reach"):
            save_crash.interrupt([sys.executable, "-c", "import time; time.sleep(30)"],
                os.environ.copy(), self.case, self.log, 0.2)


if __name__ == "__main__":
    unittest.main()
