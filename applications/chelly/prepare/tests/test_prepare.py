import fcntl
import hashlib
import io
import json
import os
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
from pathlib import Path


PREPARE = Path(__file__).parents[1] / "prepare.py"
SCRIPT = Path(__file__).parents[1] / "prepare.sh"
COLLECT = Path(__file__).parents[1] / "collect.sh"

FAKE_PODMAN = f"#!{sys.executable}\n" + r"""import json, os, subprocess, sys
args = sys.argv[1:]
log = os.environ["PODMAN_LOG"]
calls = json.load(open(log)) if os.path.exists(log) else []
stdin = sys.stdin.buffer.read() if "--interactive" in args else b""
calls.append({"args": args, "stdin": stdin.hex(), "token": os.environ.get("CHELLY_NPM_TOKEN")})
json.dump(calls, open(log, "w"))
if "--label=chelly-prepare=collect" in args:
    source = next(a.removeprefix("--volume=").split(":")[0] for a in args if a.endswith(":/src:ro"))
    script = args[args.index("-c") + 1]
    sys.exit(subprocess.run(["bash", "-c", script], cwd=source).returncode)
if args[:2] == ["network", "exists"]:
    sys.exit(1)
if "--label=chelly-prepare=prepare" in args:
    if os.environ.get("PREPARE_SLEEP"):
        open(os.environ["PREPARE_SLEEP"], "w").close()
        import time; time.sleep(30)
    sys.exit(int(os.environ.get("PREPARE_STATUS", "0")))
"""

FAKE_NEXT = """#!/bin/sh
python3 -c 'import json, os, sys; json.dump({"args": sys.argv[1:], "mounts": os.environ.get("CHELLY_ADDITIONAL_MOUNTS"), "leaked": sorted(k for k in os.environ if k.startswith("CHELLY_PREPARE_"))}, open(os.environ["NEXT_LOG"], "w"))' "$@"
"""


class PrepareTest(unittest.TestCase):
    def setUp(self):
        test_tmp = Path(os.environ.get("TEST_TMPDIR", Path.cwd() / ".test-tmp"))
        test_tmp.mkdir(parents=True, exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(dir=test_tmp)
        self.root = Path(self.temporary.name)
        self.workspaces = self.root / "workspaces"
        self.state = self.root / "state"
        self.podman = self.root / "podman"
        self.podman.write_text(FAKE_PODMAN)
        self.podman.chmod(0o755)
        self.next = self.root / "next"
        self.next.write_text(FAKE_NEXT)
        self.next.chmod(0o755)
        self.podman_log = self.root / "podman.json"
        self.next_log = self.root / "next.json"
        self.clone = self.make_clone("github.com/acme/app/main", {
            "flake.nix": "{ }\n",
            "flake.lock": "{}\n",
            "src/main.go": "package main\n",
            "go.mod": "module app\n",
            "sub/default.nix": "{ }\n",
        })
        self.env = {
            "PATH": os.environ["PATH"],
            "HOME": str(self.root / "home"),
            "CHELLY_PREPARE_NEXT": str(self.next),
            "CHELLY_PREPARE_PODMAN": str(self.podman),
            "CHELLY_PREPARE_WORKSPACES": str(self.workspaces),
            "CHELLY_PREPARE_STATE": str(self.state),
            "CHELLY_PREPARE_MOUNTS": "claude-state:/home/user/.claude",
            "CHELLY_PREPARE_COLLECT": str(COLLECT),
            "CHELLY_PREPARE_SCRIPT": str(SCRIPT),
            "CHELLY_PREPARE_RUN_ARGS": "--volume=chelly-prepare-nix:/nix",
            "CHELLY_PREPARE_HOST_ARGS": "--log-driver=none",
            "PODMAN_LOG": str(self.podman_log),
            "NEXT_LOG": str(self.next_log),
        }

    def tearDown(self):
        self.temporary.cleanup()

    def make_clone(self, project, files):
        clone = self.workspaces / project
        clone.mkdir(parents=True)
        subprocess.run(["git", "init", "-q", str(clone)], check=True)
        for name, content in files.items():
            path = clone / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
        subprocess.run(["git", "-C", str(clone), "add", "."], check=True)
        return clone

    def prepare(self, *args, cwd=None, extra_env=None):
        for log in (self.podman_log, self.next_log):
            if log.exists():
                log.unlink()
        env = dict(self.env, **(extra_env or {}))
        return subprocess.run(
            ["python3", str(PREPARE), *args], env=env, cwd=cwd or self.clone,
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )

    def calls(self, label):
        if not self.podman_log.exists():
            return []
        return [c for c in json.loads(self.podman_log.read_text()) if f"--label=chelly-prepare={label}" in c["args"]]

    def launched(self):
        return json.loads(self.next_log.read_text()) if self.next_log.exists() else None

    def approve_pending(self, result):
        line = next(l for l in result.stderr.splitlines() if "prepare approve" in l)
        approved = self.prepare(*line.split("chelly ", 1)[1].split())
        self.assertEqual(approved.returncode, 0, approved.stderr)

    def test_non_run_subcommands_go_straight_to_chelly(self):
        result = self.prepare("build")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.launched()["args"], ["build"])
        self.assertEqual(self.calls("collect"), [])

    def test_unapproved_dependency_files_stop_the_launch_with_their_diff(self):
        result = self.prepare("run")
        self.assertEqual(result.returncode, 1)
        self.assertIsNone(self.launched())
        self.assertIn("+++ github.com/acme/app/flake.nix", result.stderr)
        self.assertIn("chelly prepare approve ", result.stderr)
        self.assertEqual(result.stdout, "")

    def test_collector_has_no_network_and_reads_the_clone_read_only(self):
        self.prepare("run")
        [collect] = self.calls("collect")
        self.assertIn("--network=none", collect["args"])
        self.assertIn(f"--volume={self.clone}:/src:ro", collect["args"])

    def test_host_arguments_apply_to_both_containers(self):
        self.approve_pending(self.prepare("run"))
        self.prepare("run")
        self.assertIn("--log-driver=none", self.calls("collect")[0]["args"])
        self.assertIn("--log-driver=none", self.calls("prepare")[0]["args"])

    def test_only_tracked_dependency_files_are_collected(self):
        (self.clone / "untracked.nix").write_text("{ }\n")
        result = self.prepare("run")
        self.assertIn("sub/default.nix", result.stderr)
        self.assertIn("go.mod", result.stderr)
        self.assertNotIn("main.go", result.stderr)
        self.assertNotIn("untracked.nix", result.stderr)

    def test_approved_files_are_handed_to_the_preparation_then_chelly_starts(self):
        self.approve_pending(self.prepare("run"))
        result = self.prepare("run", "--", "claude")
        self.assertEqual(result.returncode, 0, result.stderr)
        [prep] = self.calls("prepare")
        self.assertIn("--volume=chelly-prepare-nix:/nix", prep["args"])
        self.assertEqual(prep["args"][prep["args"].index("-c") + 1], SCRIPT.read_text())
        names = tarfile.open(fileobj=io.BytesIO(bytes.fromhex(prep["stdin"]))).getnames()
        self.assertEqual(sorted(names), ["flake.lock", "flake.nix", "go.mod", "sub/default.nix"])
        self.assertEqual(self.launched()["args"], ["run", "--", "claude"])
        self.assertEqual(self.launched()["leaked"], [])

    def test_preparation_never_sees_the_clone_or_credentials(self):
        self.approve_pending(self.prepare("run"))
        self.prepare("run")
        [prep] = self.calls("prepare")
        joined = " ".join(prep["args"])
        self.assertNotIn(str(self.clone), joined)
        self.assertNotIn("claude-state", joined)
        self.assertNotIn("--env-file", joined)

    def test_changed_files_after_approval_show_only_the_change(self):
        self.approve_pending(self.prepare("run"))
        (self.clone / "flake.lock").write_text('{"changed": true}\n')
        result = self.prepare("run")
        self.assertEqual(result.returncode, 1)
        self.assertIn('+{"changed": true}', result.stderr)
        self.assertNotIn("+++ github.com/acme/app/flake.nix", result.stderr)
        self.assertIsNone(self.launched())

    def test_approval_is_shared_by_clones_of_the_same_project(self):
        self.approve_pending(self.prepare("run"))
        other = self.make_clone("github.com/acme/app/feature", {
            name: (self.clone / name).read_text()
            for name in ["flake.nix", "flake.lock", "go.mod", "sub/default.nix", "src/main.go"]
        })
        result = self.prepare("run", cwd=other)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_approve_rejects_a_hash_that_is_not_pending(self):
        self.prepare("run")
        result = self.prepare("prepare", "approve", "0" * 64)
        self.assertEqual(result.returncode, 1)
        self.assertFalse(list(self.state.rglob("approved.tar")))

    def test_files_changed_after_the_diff_are_not_approved(self):
        first = self.prepare("run")
        (self.clone / "flake.nix").write_text("{ evil = 1; }\n")
        self.prepare("run")
        stale = next(l for l in first.stderr.splitlines() if "prepare approve" in l)
        result = self.prepare(*stale.split("chelly ", 1)[1].split())
        self.assertEqual(result.returncode, 1)

    def test_handoff_clones_mounted_into_ghq_are_prepared_too(self):
        other = self.make_clone("github.com/acme/lib/topic", {"package-lock.json": "{}\n"})
        mounts = f"claude-state:/home/user/.claude,{other}:/home/warashi/ghq/github.com/acme/lib"
        result = self.prepare("run", extra_env={"CHELLY_ADDITIONAL_MOUNTS": mounts})
        self.assertIn("+++ github.com/acme/lib/package-lock.json", result.stderr)
        self.assertIn("+++ github.com/acme/app/flake.nix", result.stderr)

    def test_directories_outside_a_clone_skip_preparation(self):
        outside = self.workspaces / "scratch"
        outside.mkdir()
        result = self.prepare("run", cwd=outside)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("collect"), [])

    def test_clone_without_dependency_files_skips_preparation(self):
        bare = self.make_clone("github.com/acme/docs/main", {"README.md": "x\n"})
        result = self.prepare("run", cwd=bare)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("prepare"), [])

    def test_failed_preparation_stops_the_launch(self):
        self.approve_pending(self.prepare("run"))
        result = self.prepare("run", extra_env={"PREPARE_STATUS": "3"})
        self.assertEqual(result.returncode, 1)
        self.assertIsNone(self.launched())

    def relayed(self):
        token = self.root / "token"
        token.write_text("secret-token\n")
        self.approve_pending(self.prepare("run"))
        extra = {"CHELLY_PREPARE_NPM_TOKEN_FILE": str(token), "CHELLY_PREPARE_NPM_HOST": "npm.pkg.github.com"}
        return self.prepare("run", extra_env=extra)

    def test_private_npm_registry_is_relayed_without_handing_the_token_to_the_preparation(self):
        result = self.relayed()
        self.assertEqual(result.returncode, 0, result.stderr)
        [relay] = self.calls("relay")
        [prep] = self.calls("prepare")
        self.assertEqual(relay["token"], "secret-token")
        self.assertNotIn("secret-token", " ".join(relay["args"]))
        self.assertIsNone(prep["token"])
        self.assertNotIn("secret-token", " ".join(prep["args"]))
        self.assertIn("--env=CHELLY_PREPARE_NPM_HOST=npm.pkg.github.com", prep["args"])
        relay_url = next(a for a in prep["args"] if a.startswith("--env=CHELLY_PREPARE_NPM_RELAY="))
        name = next(a.removeprefix("--name=") for a in relay["args"] if a.startswith("--name="))
        self.assertEqual(relay_url, f"--env=CHELLY_PREPARE_NPM_RELAY=http://{name}:8080/")

    def test_relay_shares_an_isolated_network_only_with_the_preparation_and_is_removed_afterwards(self):
        self.relayed()
        calls = json.loads(self.podman_log.read_text())
        [relay] = self.calls("relay")
        [prep] = self.calls("prepare")
        name = next(a.removeprefix("--name=") for a in relay["args"] if a.startswith("--name="))
        networks = lambda call: [a for a in call["args"] if a.startswith("--network=")]
        self.assertEqual(networks(relay), ["--network=chelly-prepare"])
        self.assertEqual(networks(prep), ["--network=chelly-prepare"])
        self.assertIn(["network", "create", "--opt=isolate=strict", "chelly-prepare"], [c["args"] for c in calls])
        self.assertEqual(calls[-1]["args"], ["rm", "--force", "--time=0", name])

    def test_relay_has_a_time_limit(self):
        self.relayed()
        [relay] = self.calls("relay")
        self.assertTrue(any(a.startswith("--timeout=") for a in relay["args"]))

    def test_relay_is_removed_when_the_launch_is_terminated(self):
        token = self.root / "token"
        token.write_text("secret-token\n")
        self.approve_pending(self.prepare("run"))
        started = self.root / "started"
        env = dict(self.env, CHELLY_PREPARE_NPM_TOKEN_FILE=str(token), PREPARE_SLEEP=str(started))
        process = subprocess.Popen(["python3", str(PREPARE), "run"], env=env, cwd=self.clone,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        deadline = time.time() + 10
        while not started.exists() and time.time() < deadline:
            time.sleep(0.05)
        process.send_signal(signal.SIGTERM)
        process.wait(timeout=10)
        calls = json.loads(self.podman_log.read_text())
        [relay] = [c for c in calls if "--label=chelly-prepare=relay" in c["args"]]
        name = next(a.removeprefix("--name=") for a in relay["args"] if a.startswith("--name="))
        self.assertIn(["rm", "--force", "--time=0", name], [c["args"] for c in calls])
        self.assertIsNone(self.launched())

    def test_preparation_runs_on_the_isolated_network_without_a_relay_too(self):
        self.approve_pending(self.prepare("run"))
        self.prepare("run")
        [prep] = self.calls("prepare")
        self.assertIn("--network=chelly-prepare", prep["args"])

    def egress_env(self, status=0):
        setup = self.root / "setup"
        setup.write_text(f"""#!/bin/sh
python3 -c 'import json, os; log = os.environ["PODMAN_LOG"]; calls = json.load(open(log)) if os.path.exists(log) else []; calls.append({{"args": ["setup"]}}); json.dump(calls, open(log, "w"))'
exit {status}
""")
        setup.chmod(0o755)
        return {
            "CHELLY_PREPARE_NETWORK": "chelly-egress-prepare",
            "CHELLY_PREPARE_SETUP": str(setup),
            "CHELLY_PREPARE_RELAY_NETWORKS": "chelly-egress",
        }

    def test_configured_network_is_set_up_by_its_owner_before_the_preparation(self):
        self.approve_pending(self.prepare("run"))
        result = self.prepare("run", extra_env=self.egress_env())
        self.assertEqual(result.returncode, 0, result.stderr)
        args = [c["args"] for c in json.loads(self.podman_log.read_text())]
        [prep] = self.calls("prepare")
        self.assertLess(args.index(["setup"]), args.index(prep["args"]))
        self.assertIn("--network=chelly-egress-prepare", prep["args"])
        self.assertFalse(any(a[:2] == ["network", "create"] for a in args))

    def test_failed_network_setup_stops_the_launch(self):
        self.approve_pending(self.prepare("run"))
        result = self.prepare("run", extra_env=self.egress_env(status=1))
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.calls("prepare"), [])
        self.assertIsNone(self.launched())

    def test_relay_reaches_its_upstream_through_the_configured_networks(self):
        token = self.root / "token"
        token.write_text("secret-token\n")
        self.approve_pending(self.prepare("run"))
        self.prepare("run", extra_env=dict(self.egress_env(), CHELLY_PREPARE_NPM_TOKEN_FILE=str(token)))
        [relay] = self.calls("relay")
        [prep] = self.calls("prepare")
        networks = lambda call: [a for a in call["args"] if a.startswith("--network=")]
        self.assertEqual(networks(relay), ["--network=chelly-egress", "--network=chelly-egress-prepare"])
        self.assertEqual(networks(prep), ["--network=chelly-egress-prepare"])

    def test_symlinks_are_not_collected(self):
        (self.clone / "link.nix").symlink_to("/etc/passwd")
        subprocess.run(["git", "-C", str(self.clone), "add", "link.nix"], check=True)
        result = self.prepare("run")
        self.assertNotIn("link.nix", result.stderr)

    def test_state_is_written_only_under_the_state_directory(self):
        self.approve_pending(self.prepare("run"))
        approved = list(self.state.rglob("approved.tar"))
        self.assertEqual([p.relative_to(self.state).parent.as_posix() for p in approved], ["github.com/acme/app"])


class PrepareScriptTest(unittest.TestCase):
    def setUp(self):
        test_tmp = Path(os.environ.get("TEST_TMPDIR", Path.cwd() / ".test-tmp"))
        test_tmp.mkdir(parents=True, exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(dir=test_tmp)
        self.cache = Path(self.temporary.name)

    def tearDown(self):
        self.temporary.cleanup()

    def test_prepared_set_returns_without_waiting_for_another_preparation(self):
        digest, images = "a" * 64, "docker.io/library/postgres:17"
        stamp = hashlib.sha256(f"{digest}\n{images}".encode()).hexdigest()
        (self.cache / "prepared").mkdir()
        (self.cache / "prepared" / stamp).touch()
        with open(self.cache / ".lock", "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            result = subprocess.run(
                ["bash", str(SCRIPT), digest],
                env={"PATH": os.environ["PATH"], "CHELLY_PREPARE_CACHE": str(self.cache), "CHELLY_PREPARE_IMAGES": images},
                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10,
            )
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
