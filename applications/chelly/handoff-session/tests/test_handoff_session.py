import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path


SESSION = Path(__file__).parents[1] / "handoff-session.sh"
HANDOFF = Path(os.environ.get(
    "CHELLY_HANDOFF_SCRIPT", Path(__file__).parents[3] / "git" / "handoff" / "chelly-handoff.sh"))

FAKE_CHELLY = """#!/bin/sh
python3 -c 'import json, os, sys; json.dump({"args": sys.argv[1:], "cwd": os.getcwd(), "mounts": os.environ.get("CHELLY_ADDITIONAL_MOUNTS"), "leaked": sorted(k for k in os.environ if k.startswith("HANDOFF_SESSION_"))}, open(os.environ["CHELLY_LOG"], "w"))' "$@"
"""

FAKE_PODMAN = """#!/bin/sh
case "$1" in
ps)
  if [ -n "$PODMAN_PS_LEFT" ]; then
    left=$(cat "$PODMAN_PS_LEFT")
    [ "$left" -gt 0 ] || exit 0
    echo $((left - 1)) >"$PODMAN_PS_LEFT"
  fi
  cat "$PODMAN_CONTAINERS" ;;
inspect) cat "$PODMAN_SOURCES" ;;
*) exit 90 ;;
esac
"""

BASE = "/nix:/nix:ro,claude-state:/home/user/.claude"


class HandoffSessionTest(unittest.TestCase):
    def setUp(self):
        test_tmp = Path(os.environ.get("TEST_TMPDIR", Path.cwd() / ".test-tmp"))
        test_tmp.mkdir(parents=True, exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(dir=test_tmp)
        self.root = Path(self.temporary.name)
        self.workspaces = self.root / "workspaces"
        self.workspaces.mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        for name, text in (
            ("chelly", FAKE_CHELLY),
            ("podman", FAKE_PODMAN),
            ("chelly-handoff", f'#!/bin/sh\nexec bash {HANDOFF} "$@"\n'),
        ):
            path = self.bin / name
            path.write_text(text)
            path.chmod(0o755)
        self.log = self.root / "chelly.json"
        self.containers = self.root / "containers"
        self.sources = self.root / "sources"
        self.containers.write_text("")
        self.sources.write_text("")
        self.fixed = self.clone("github.com/example/notes/notes")
        self.env = {
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "HANDOFF_SESSION_WORKSPACES": str(self.workspaces),
            "HANDOFF_SESSION_MOUNTS": BASE,
            "HANDOFF_SESSION_FIXED": str(self.fixed),
            "HANDOFF_SESSION_DIRECTORY": str(self.fixed),
            "HANDOFF_SESSION_CHELLY": str(self.bin / "chelly"),
            "CHELLY_LOG": str(self.log),
            "PODMAN_CONTAINERS": str(self.containers),
            "PODMAN_SOURCES": str(self.sources),
            "HANDOFF_SESSION_BUSY_WAIT": "0",
        }

    def tearDown(self):
        self.temporary.cleanup()

    def clone(self, path):
        clone = self.workspaces / path
        (clone / ".git").mkdir(parents=True)
        return clone

    def session(self, *args, cwd=None, check=True):
        if self.log.exists():
            self.log.unlink()
        return subprocess.run(
            ["bash", str(SESSION), *args], cwd=cwd or self.root, env=self.env,
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=check,
        )

    def launched(self):
        return json.loads(self.log.read_text()) if self.log.exists() else None

    def mounts(self):
        mounts = self.launched()["mounts"]
        self.assertTrue(mounts.startswith(BASE + ","), mounts)
        return sorted(mounts[len(BASE) + 1:].split(","))

    def test_other_commands_and_single_runs_go_straight_to_chelly(self):
        self.session("__complete", "run", "")
        self.assertEqual(self.launched(), {"args": ["__complete", "run", ""], "cwd": str(self.root),
                                           "mounts": None, "leaked": []})
        self.session("run", "--", "claude")
        self.assertEqual(self.launched(), {"args": ["run", "--", "claude"], "cwd": str(self.root),
                                           "mounts": None, "leaked": []})

    def test_handoff_starts_in_the_session_directory_from_anywhere(self):
        lib = self.clone("github.com/acme/lib/fix")
        app = self.clone("github.com/example/app/fix")
        for cwd in (self.root, lib, app):
            self.session("--handoff", "fix", "run", cwd=cwd)
            self.assertEqual(self.launched()["cwd"], str(self.fixed), cwd)
            self.assertEqual(len(self.mounts()), 2, cwd)
        self.session("--handoff", "main", "run", cwd=lib)
        self.assertEqual(self.launched()["cwd"], str(self.fixed))

    def test_handoff_keeps_the_mounts_an_outer_entrance_already_added(self):
        # profile の入口が設定の mount に足した分を、集めた clone で置き換えない。
        self.clone("github.com/acme/lib/fix")
        self.env["CHELLY_ADDITIONAL_MOUNTS"] = BASE + ",/settings.json:/etc/settings.json:ro"
        self.session("--handoff", "fix", "run")
        self.assertEqual(self.mounts(), sorted([
            "/settings.json:/etc/settings.json:ro",
            f"{self.workspaces}/github.com/acme/lib/fix:/home/warashi/ghq/github.com/acme/lib",
        ]))

    def complete(self, *args, command="__complete"):
        result = self.session(command, *args)
        self.assertIsNone(self.launched())
        lines = result.stdout.decode().splitlines()
        self.assertEqual(lines[-1], ":4")
        return lines[:-1]

    def test_handoff_completes_the_names_a_session_would_collect(self):
        self.clone("github.com/acme/lib/fix")
        self.clone("github.com/example/app/fix")
        self.clone("github.com/acme/lib/x-" + "ログイン".encode().hex())
        self.clone("github.com/acme/lib/feature")
        self.clone("github.com/acme/lib/main")
        self.clone("github.com/example/notes/only-notes")
        self.clone("repo/lone")
        self.clone("github.com/acme/lib/x-666978")
        (self.workspaces / "github.com" / "acme" / "lib" / "nogit").mkdir()
        self.assertEqual(self.complete("--handoff", ""), [
            "feature\tgithub.com/acme/lib",
            "fix\tgithub.com/acme/lib, github.com/example/app",
            "ログイン\tgithub.com/acme/lib",
        ])
        self.assertEqual(self.complete("--handoff", "f"), [
            "feature\tgithub.com/acme/lib",
            "fix\tgithub.com/acme/lib, github.com/example/app",
        ])
        self.assertEqual(self.complete("--handoff", "fi", command="__completeNoDesc"), ["fix"])

    def test_handoff_completes_run_after_the_name_and_chelly_after_run(self):
        self.assertEqual(self.complete("--handoff", "fix", ""), ["run"])
        self.assertEqual(self.complete("--handoff", "fix", "b"), [])
        self.clone("github.com/acme/lib/fix")
        self.assertEqual(self.complete("--handoff", "fix", "build", ""), [])
        self.session("__complete", "--handoff", "fix", "run", "--", "")
        self.assertEqual(self.launched()["args"], ["__complete", "run", "--", ""])
        self.session("__completeNoDesc", "--handoff", "fix", "run", "")
        self.assertEqual(self.launched()["args"], ["__completeNoDesc", "run", ""])

    def test_handoff_completion_works_without_a_workspace(self):
        self.env["HANDOFF_SESSION_WORKSPACES"] = str(self.root / "missing")
        self.assertEqual(self.complete("--handoff", ""), [])

    def test_handoff_mounts_every_clone_of_the_name_at_its_ghq_path(self):
        lib = self.clone("github.com/acme/lib/fix")
        app = self.clone("github.com/example/app/fix")
        deep = self.clone("gitlab.com/group/sub/tool/fix")
        self.clone("github.com/example/app/other")
        (lib / "deps" / "fix" / ".git").mkdir(parents=True)
        (self.workspaces / "github.com" / "example" / "empty" / "fix").mkdir(parents=True)
        self.session("--handoff", "fix", "run", "--", "claude", cwd=self.fixed)
        self.assertEqual(self.launched()["args"], ["run", "--", "claude"])
        self.assertEqual(self.launched()["leaked"], [])
        self.assertEqual(self.mounts(), sorted([
            f"{lib}:/home/warashi/ghq/github.com/acme/lib",
            f"{app}:/home/warashi/ghq/github.com/example/app",
            f"{deep}:/home/warashi/ghq/gitlab.com/group/sub/tool",
        ]))

    def test_handoff_name_is_resolved_to_the_id_chelly_handoff_uses(self):
        name = "ログイン/修正"
        clone = self.clone("github.com/acme/lib/x-" + name.encode().hex())
        self.session("--handoff", name, "run")
        self.assertEqual(self.mounts(), [f"{clone}:/home/warashi/ghq/github.com/acme/lib"])

    def test_default_branch_names_start_a_single_session(self):
        self.clone("github.com/acme/lib/main")
        self.clone("github.com/acme/app/master")
        for name in ("main", "master"):
            result = self.session("--handoff", name, "run")
            self.assertEqual(self.launched()["mounts"], None, name)
            self.assertIn(name.encode(), result.stderr)

    def test_projects_mounted_by_the_settings_are_not_mounted_twice(self):
        self.clone("github.com/example/notes/fix")
        lib = self.clone("github.com/acme/lib/fix")
        self.session("--handoff", "fix", "run")
        self.assertEqual(self.mounts(), [f"{lib}:/home/warashi/ghq/github.com/acme/lib"])

    def test_clones_reached_through_symlinks_are_not_collected(self):
        outside = self.root / "outside"
        (outside / "acme" / "lib" / "fix" / ".git").mkdir(parents=True)
        (self.workspaces / "github.com").mkdir(exist_ok=True)
        (self.workspaces / "github.com" / "evil").symlink_to(outside)
        (self.workspaces / "github.com" / "acme").mkdir()
        (self.workspaces / "github.com" / "acme" / "fix").symlink_to(outside / "acme" / "lib" / "fix")
        result = self.session("--handoff", "fix", "run", check=False)
        self.assertEqual(result.returncode, 1)
        self.assertIn(b"no workspace", result.stderr)
        self.assertIsNone(self.launched())

    def test_unknown_or_malformed_handoff_does_not_start(self):
        result = self.session("--handoff", "nothing", "run", check=False)
        self.assertEqual(result.returncode, 1)
        self.assertIn(b"no workspace", result.stderr)
        for args in (("--handoff",), ("--handoff", "fix"), ("--handoff", "fix", "build"),
                     ("--handoff", "", "run"), ("--handoff", "a\tb", "run")):
            result = self.session(*args, check=False)
            self.assertNotEqual(result.returncode, 0, args)
            self.assertIsNone(self.launched(), args)

    def running(self, *sources):
        self.containers.write_text("abc\n" if sources else "")
        self.sources.write_text("".join(f"{source}\n" for source in sources))

    def test_handoff_refuses_clones_another_container_mounts(self):
        lib = self.clone("github.com/acme/lib/fix")
        app = self.clone("github.com/example/app/fix")
        self.running("/nix", "claude-state", str(self.fixed), f"{app}/sub")
        result = self.session("--handoff", "fix", "run", cwd=self.fixed, check=False)
        self.assertEqual(result.returncode, 1)
        self.assertIn(str(app).encode(), result.stderr)
        self.assertNotIn(str(lib).encode(), result.stderr)
        self.assertIsNone(self.launched())

    def test_handoff_waits_for_the_container_it_replaces_to_stop(self):
        # /clear や /resume は古い agent を止めてすぐ起動し直すが、コンテナはその後で消える。
        app = self.clone("github.com/example/app/fix")
        self.running(str(app))
        left = self.root / "ps-left"
        left.write_text("2")
        self.env["PODMAN_PS_LEFT"] = str(left)
        self.env["HANDOFF_SESSION_BUSY_WAIT"] = "10"
        self.session("--handoff", "fix", "run", cwd=self.fixed)
        self.assertEqual(self.mounts(), [f"{app}:/home/warashi/ghq/github.com/example/app"])
        self.assertEqual(self.launched()["leaked"], [])

    def test_handoff_refuses_a_container_still_running_after_the_wait(self):
        app = self.clone("github.com/example/app/fix")
        self.running(str(app))
        self.env["HANDOFF_SESSION_BUSY_WAIT"] = "1"
        result = self.session("--handoff", "fix", "run", cwd=self.fixed, check=False)
        self.assertEqual(result.returncode, 1)
        self.assertIn(str(app).encode(), result.stderr)
        self.assertIsNone(self.launched())

    def test_single_run_refuses_a_clone_a_handoff_session_uses(self):
        app = self.clone("github.com/example/app/fix")
        (app / "sub").mkdir()
        self.running(str(app))
        result = self.session("run", cwd=app / "sub", check=False)
        self.assertEqual(result.returncode, 1)
        self.assertIn(str(app).encode(), result.stderr)
        self.assertIsNone(self.launched())

    def test_fixed_clones_and_the_workspace_root_are_shared_freely(self):
        # 固定の clone は複数のセッションが同時に書く前提で、chelly-handoff の転送は領域の
        # root から起動する。どちらも使用中の判定に入れない。
        self.clone("github.com/acme/lib/fix")
        self.running(str(self.fixed), str(self.workspaces))
        self.session("run", cwd=self.fixed)
        self.assertEqual(self.launched()["args"], ["run"])
        self.session("--handoff", "fix", "run", cwd=self.fixed)
        self.assertEqual(len(self.mounts()), 1)
        self.env["PODMAN_CONTAINERS"] = str(self.root / "missing")
        self.session("run", "--", "bash", cwd=self.workspaces)
        self.assertEqual(self.launched()["args"], ["run", "--", "bash"])

    def test_session_does_not_start_when_running_containers_are_unknown(self):
        self.clone("github.com/acme/lib/fix")
        self.env["PODMAN_CONTAINERS"] = str(self.root / "missing")
        result = self.session("--handoff", "fix", "run", check=False)
        self.assertEqual(result.returncode, 1)
        self.assertIsNone(self.launched())


if __name__ == "__main__":
    unittest.main()
