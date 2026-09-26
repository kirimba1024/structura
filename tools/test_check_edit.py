import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
from time import monotonic, sleep

import pytest


spec = importlib.util.spec_from_file_location("check_edit", Path(__file__).with_name("check_edit.py"))
checks = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checks)


def test_links_skip_code_and_verify_moved_files_and_duplicate_anchors(tmp_path):
    target = tmp_path / "guide.md"
    target.write_text("# Актуальное\n## State\n## State\n", encoding="utf-8")
    source = tmp_path / "README.md"
    source.write_text('[one](guide.md#актуальное)\n[two](guide.md#state-1)\n```md\n[example](missing.md)\n```\n', encoding="utf-8")
    assert checks.check_links([source, target]) == 2
    target.rename(tmp_path / "moved.md")
    with pytest.raises(ValueError, match="missing guide.md"):
        checks.check_links([source])
    source.write_text('[bad](moved.md#unknown)\n')
    with pytest.raises(ValueError, match="missing anchor"):
        checks.check_links([source])


@pytest.mark.parametrize("command, status", [([sys.executable, "-c", "raise SystemExit(7)"], "failed"),
                                          (["/missing/structura-check-executable"], "failed"),
                                          ([sys.executable, "-c", "import time; time.sleep(30)"], "timeout")])
def test_failed_step_stays_failed(tmp_path, command, status):
    result = checks.run_step("failure", command, tmp_path, tmp_path, 0.1)
    assert result["status"] == status
    assert Path(result["log"]).exists()


def test_main_stops_at_failure_and_rejects_reused_output(tmp_path, monkeypatch):
    output = tmp_path / "checks"
    monkeypatch.setattr(sys, "argv", ["check_edit.py", "full", "--output", str(output)])
    commands = [("fails", [sys.executable, "-c", "raise SystemExit(2)"], tmp_path),
                ("never", [sys.executable, "-c", "print('must not run')"], tmp_path)]
    monkeypatch.setattr(checks, "steps", lambda *args: iter(commands))
    assert checks.main() == 1
    report = json.loads((output / "result.json").read_text())
    assert report["status"] == "failed"
    assert [step["name"] for step in report["steps"]] == ["fails"]
    assert not (output / "never.log").exists()
    with pytest.raises(FileExistsError):
        checks.main()


@pytest.mark.parametrize("timeout", ["0", "-1", "nan", "inf"])
def test_invalid_timeout_is_rejected(monkeypatch, timeout):
    monkeypatch.setattr(sys, "argv", ["check_edit.py", "full", "--timeout", timeout])
    with pytest.raises(SystemExit) as error:
        checks.main()
    assert error.value.code == 2


@pytest.mark.skipif(os.name != "posix", reason="POSIX process groups")
def test_timeout_terminates_descendants_even_when_parent_exits_first(tmp_path):
    marker = tmp_path / "child.pid"
    child = "import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(60)"
    parent = (f"import subprocess, sys, time; p = subprocess.Popen([sys.executable, '-c', {child!r}]); "
              f"open({str(marker)!r}, 'w').write(str(p.pid)); time.sleep(60)")
    result = checks.run_step("tree", [sys.executable, "-c", parent], tmp_path, tmp_path, 1)
    assert result["status"] == "timeout"
    pid = marker.read_text()
    deadline = monotonic() + 5
    while monotonic() < deadline:
        state = subprocess.run(["ps", "-o", "stat=", "-p", pid], capture_output=True, text=True).stdout.strip()
        if not state or state.startswith("Z"):
            break
        sleep(0.05)
    else:
        os.kill(int(pid), 9)
        pytest.fail("A child survived the timeout")


def test_cpu_profile_excludes_graphics_and_runs_widgets_without_a_display(tmp_path):
    steps = list(checks.steps('cpu', tmp_path))
    assert [name for name, _, _ in steps] == ['docs', 'ruff', 'mypy', 'lod_runtime', 'pytest']
    command = steps[-1][1]
    for name in checks.GRAPHICS_TESTS:
        path = checks.EDIT / 'tests' / f'test_{name}.py'
        assert path.is_file() and f'--ignore={path}' in command
    result = checks.run_step('environment', [sys.executable, '-c',
                             'import os; assert os.environ["QT_QPA_PLATFORM"] == "offscreen"'],
                             tmp_path, tmp_path, 5, offscreen=True)
    assert result['status'] == 'passed'
