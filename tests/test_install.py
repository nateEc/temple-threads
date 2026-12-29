"""Exercise the installer with a temporary home, fake jobs and no network."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


INSTALL = Path(__file__).resolve().parents[1] / "scripts/install.sh"

# Inject only in a private copy of the installer. Keep the real HTTP endpoint
# and launchd entirely out of the test, including on a developer's Mac.
FAKE_HTTP = """
import http.client, io, os, subprocess, time
scenario = os.environ["SCENARIO"]
time.sleep = lambda _: None
time.monotonic = iter(range(1000)).__next__
class Client:
    def __init__(self, host, port, timeout):
        assert host == '127.0.0.1' and port == 8764 and timeout > 0
    def request(self, method, path):
        assert (method, path) == ('GET', '/health')
    def getresponse(self):
        data = b'{"service":"temple-threads","version":"1.3.2","pid":123}'
        if scenario == 'wrong-pid':
            data = data.replace(b'123', b'999')
        if scenario == 'busy':
            data = b'<html>Another service</html>'
        response = io.BytesIO(data)
        response.status = 200
        return response
    def close(self):
        pass
http.client.HTTPConnection = Client
"""


@unittest.skipUnless(sys.platform == "darwin" and os.geteuid() != 0, "macOS user install")
class InstallTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.bin = self.home / "scripts"
        self.bin.mkdir()
        # Deliberately exclude the system launchctl from PATH.
        for name in ("dirname", "mktemp", "mkdir", "touch", "mv", "cp", "rm"):
            (self.bin / name).symlink_to(shutil.which(name))
        self.stub("build.sh", "mkdir -p 'build/Temple Threads.app/Contents'")
        self.stub("codesign", "exit 0")
        self.stub("ditto", 'cp -R "$1" "$2"')
        self.stub("plutil", 'case "$2" in CFBundleIdentifier) echo com.local.temple-threads;; *) echo 1.3.2;; esac')
        self.stub("launchctl", """
        case "$1" in
            print)
                [[ "$2" == */com.local.temple-threads ]] && pid=456 || pid=123
                if [[ $pid == 456 && $SCENARIO == ui-down ]]; then exit 1; fi
                printf '    state = running\\n    pid = %s\\n' "$pid";;
            bootstrap)
                if [[ "$3" == */com.local.temple-threads.plist && ! -f "$HOME/Applications/Temple Threads.app/old" ]]; then
                    echo migrated > "$HOME/Library/Application Support/Temple Threads/tracked.json"
                fi;;
            bootout) exit 0;;
            *) exit 1;;
        esac""")
        self.app = self.home / "Applications/Temple Threads.app"
        self.app.mkdir(parents=True)
        (self.app / "old").touch()
        self.agent = self.home / "Library/LaunchAgents/com.local.codex-four-thread-dashboard.plist"
        self.agent.parent.mkdir(parents=True)
        self.agent.write_text("old job")
        self.tracked = self.home / "Library/Application Support/Temple Threads/tracked.json"
        self.tracked.parent.mkdir(parents=True)
        self.tracked.write_text("[]")

    def stub(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/bash\nset -eu\n" + body)
        path.chmod(0o700)

    def install(self, scenario):
        install = self.bin / "install.sh"
        marker = "<<'PY_READY'\n"
        source = INSTALL.read_text()
        self.assertIn(marker, source)
        install.write_text(source.replace(marker, marker + FAKE_HTTP))
        result = subprocess.run(["/bin/bash", str(install)], capture_output=True, text=True,
                                env=dict(HOME=str(self.home), PATH=str(self.bin), SCENARIO=scenario),
                                timeout=12)
        if scenario == "ok":
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Installed ", result.stdout)
            self.assertFalse((self.app / "old").exists())
            self.assertNotEqual(self.agent.read_text(), "old job")
            self.assertEqual(self.tracked.read_text().strip(), "migrated")
        else:
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertNotIn("Installed ", result.stdout)
            self.assertTrue((self.app / "old").exists(), result.stderr)
            self.assertEqual(self.agent.read_text(), "old job")
            self.assertEqual(self.tracked.read_text(), "[]")
        return result.stderr

    def test_healthy_jobs_without_codex_database(self):
        self.install("ok")

    def test_wrong_dashboard_pid(self):
        self.assertIn("8764", self.install("wrong-pid"))

    def test_port_in_use(self):
        self.assertIn("8764", self.install("busy"))

    def test_ui_failed_after_watch_list_migration(self):
        self.assertIn("menu bar", self.install("ui-down"))
