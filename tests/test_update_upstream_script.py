"""Exercise the updater with real disposable Git remotes, without network/pushes to GitHub.

Run: python3 -m unittest discover -s tests -p test_update_upstream_script.py
Only npm/node are stubbed; merge, conflicts, backup and push use real Git.
"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "scripts/update-upstream.sh"


class UpdateUpstreamTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="vmlx-updater-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.env = dict(os.environ)
        settings = {
            "user.name": "Updater Test", "user.email": "test@example.invalid",
            "commit.gpgsign": "false", "core.hooksPath": "/dev/null",
        }
        self.env["GIT_CONFIG_COUNT"] = str(len(settings))
        for n, (key, value) in enumerate(settings.items()):
            self.env[f"GIT_CONFIG_KEY_{n}"] = key
            self.env[f"GIT_CONFIG_VALUE_{n}"] = value
        self.upstream = self.root / "upstream.git"
        self.fork = self.root / "fork.git"
        self.seed = self.root / "seed"
        self.work = self.root / "work"
        for path in (self.upstream, self.fork):
            self.git(self.root, "init", "--bare", "--initial-branch=main", str(path))
        self.git(self.root, "init", "--initial-branch=main", str(self.seed))
        (self.seed / "scripts").mkdir()
        shutil.copy2(SCRIPT, self.seed / "scripts/update-upstream.sh")
        (self.seed / "vmlx_engine").mkdir()
        (self.seed / "vmlx_engine/__init__.py").write_text("VERSION = 1\n")
        (self.seed / "panel").mkdir()
        (self.seed / "panel/package.json").write_text("{}\n")
        (self.seed / "conflict.txt").write_text("base\n")
        self.commit(self.seed)
        self.git(self.seed, "remote", "add", "origin", str(self.upstream))
        self.git(self.seed, "push", "origin", "main")
        self.git(self.seed, "push", str(self.fork), "main")
        self.git(self.root, "clone", str(self.upstream), str(self.work))
        self.git(self.work, "remote", "add", "fork", str(self.fork))
        self.original_fork = self.git(self.fork, "rev-parse", "main")
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        (bin_dir / "node").write_text("#!/bin/sh\nexit 0\n")
        (bin_dir / "npm").write_text(
            '#!/bin/sh\nif [ "$1" = test ] && [ "${SYNC_TEST_FAIL:-0}" = 1 ]; '
            'then exit 9; fi\nexit 0\n'
        )
        for path in bin_dir.iterdir():
            path.chmod(0o755)
        self.env.update(
            PATH=f"{bin_dir}:{self.env['PATH']}",
            VMLX_SYNC_UPSTREAM_URL=str(self.upstream),
            VMLX_SYNC_FORK_URL=str(self.fork),
        )

    def git(self, cwd, *args):
        result = subprocess.run(["git", *args], cwd=cwd, env=self.env,
                                text=True, capture_output=True)
        if result.returncode:
            self.fail(result.stderr)
        return result.stdout.strip()

    def commit(self, cwd):
        self.git(cwd, "add", ".")
        self.git(cwd, "commit", "-m", "fixture change")

    def upstream_change(self, file="upstream.txt"):
        (self.seed / file).write_text("upstream update\n")
        self.commit(self.seed)
        self.git(self.seed, "push", "origin", "main")

    def run_update(self, *args, success=True):
        result = subprocess.run(["bash", "scripts/update-upstream.sh", *args],
                                cwd=self.work, env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result

    def assert_not_pushed(self):
        self.assertEqual(self.git(self.fork, "rev-parse", "main"), self.original_fork)

    def test_merge_preserves_local_changes_and_pushes(self):
        (self.work / "custom.txt").write_text("personal feature\n")
        self.commit(self.work)
        before = self.git(self.work, "rev-parse", "HEAD")
        self.upstream_change()
        self.run_update()
        self.assertEqual(self.git(self.fork, "rev-parse", "main"),
                         self.git(self.work, "rev-parse", "HEAD"))
        self.assertEqual((self.work / "custom.txt").read_text(), "personal feature\n")
        self.assertTrue((self.work / "upstream.txt").exists())
        backups = self.git(self.work, "for-each-ref", "--format=%(objectname)", "refs/heads/backup/")
        self.assertIn(before, backups)

    def test_conflict_stops_without_push(self):
        (self.work / "conflict.txt").write_text("personal change\n")
        self.commit(self.work)
        self.upstream_change("conflict.txt")
        self.run_update(success=False)
        self.assertTrue((self.work / ".git/MERGE_HEAD").exists())
        self.assert_not_pushed()

    def test_validation_failure_stops_without_push(self):
        self.upstream_change()
        self.env["SYNC_TEST_FAIL"] = "1"
        self.run_update(success=False)
        self.assert_not_pushed()

    def test_dirty_tree_stops_before_merge(self):
        self.upstream_change()
        (self.work / "conflict.txt").write_text("unsaved change\n")
        self.run_update(success=False)
        self.assertFalse((self.work / "upstream.txt").exists())
        self.assert_not_pushed()

    def test_wrong_push_target_is_rejected(self):
        self.git(self.work, "remote", "set-url", "--push", "fork", str(self.upstream))
        self.run_update(success=False)
        self.assert_not_pushed()

    def test_no_push_option(self):
        self.upstream_change()
        self.run_update("--no-push")
        self.assertTrue((self.work / "upstream.txt").exists())
        self.assert_not_pushed()


if __name__ == "__main__":
    unittest.main()
