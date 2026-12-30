import fcntl
import io
import json
import os
import select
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
    mount = dict(o.partition("=")[::2] for o in next(a for a in args if a.startswith("--mount=")).removeprefix("--mount=").split(","))
    source = os.path.join(os.environ["FAKE_VOLUMES"], mount["source"], mount["subpath"])
    script = args[args.index("-c") + 1]
    sys.exit(subprocess.run(["bash", "-c", script], cwd=source).returncode)
if args[:2] == ["network", "exists"]:
    sys.exit(1)
if "--label=chelly-prepare=prepare" in args:
    print("prepare stdout", flush=True)
    print("prepare stderr", file=sys.stderr, flush=True)
    if os.environ.get("PREPARE_SLEEP"):
        open(os.environ["PREPARE_SLEEP"], "w").close()
        import time; time.sleep(30)
    sys.exit(int(os.environ.get("PREPARE_STATUS", "0")))
"""


class PrepareTest(unittest.TestCase):
    def setUp(self):
        test_tmp = Path(os.environ.get("TEST_TMPDIR", Path.cwd() / ".test-tmp"))
        test_tmp.mkdir(parents=True, exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(dir=test_tmp)
        self.root = Path(self.temporary.name)
        self.volumes = self.root / "volumes"
        self.podman = self.root / "podman"
        self.podman.write_text(FAKE_PODMAN)
        self.podman.chmod(0o755)
        self.podman_log = self.root / "podman.json"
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
            "CHELLY_PREPARE_PODMAN": str(self.podman),
            "CHELLY_PREPARE_COLLECT": str(COLLECT),
            "CHELLY_PREPARE_SCRIPT": str(SCRIPT),
            "CHELLY_PREPARE_RUN_ARGS": "--volume=chelly-prepare-nix:/nix",
            "CHELLY_PREPARE_HOST_ARGS": "--log-driver=none",
            "PODMAN_LOG": str(self.podman_log),
            "FAKE_VOLUMES": str(self.volumes),
            "CHELLY_HANDOFF_VOLUME": "handoff",
            "CHELLY_RUN_CLONES": "github.com/acme/app/main",
        }

    def tearDown(self):
        self.temporary.cleanup()

    def make_clone(self, project, files):
        clone = self.volumes / "handoff" / project
        clone.mkdir(parents=True)
        subprocess.run(["git", "init", "-q", str(clone)], check=True)
        for name, content in files.items():
            path = clone / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
        subprocess.run(["git", "-C", str(clone), "add", "."], check=True)
        return clone

    def add_submodule(self, path, files):
        library = self.root / "library"
        subprocess.run(["git", "init", "-q", str(library)], check=True)
        for name, content in files.items():
            (library / name).write_text(content)
        subprocess.run(["git", "-C", str(library), "add", "."], check=True)
        subprocess.run(["git", "-C", str(library), "-c", "user.name=t", "-c", "user.email=t@example.com",
                        "commit", "-q", "-m", "init"], check=True)
        subprocess.run(["git", "-C", str(self.clone), "-c", "protocol.file.allow=always",
                        "submodule", "--quiet", "add", str(library), path], check=True)

    def prepare(self, *args, extra_env=None):
        if self.podman_log.exists():
            self.podman_log.unlink()
        env = dict(self.env, **(extra_env or {}))
        return subprocess.run(
            ["python3", str(PREPARE), *args], env=env, cwd=self.root,
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )

    def calls(self, label):
        if not self.podman_log.exists():
            return []
        return [c for c in json.loads(self.podman_log.read_text()) if f"--label=chelly-prepare={label}" in c["args"]]

    def prepared_files(self):
        [prep] = self.calls("prepare")
        return sorted(tarfile.open(fileobj=io.BytesIO(bytes.fromhex(prep["stdin"]))).getnames())

    def test_arguments_are_refused(self):
        result = self.prepare("run")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.calls("collect"), [])

    def test_collector_has_no_network_and_reads_the_clone_read_only(self):
        self.prepare()
        [collect] = self.calls("collect")
        self.assertIn("--network=none", collect["args"])
        self.assertIn("--mount=type=volume,source=handoff,destination=/src,subpath=github.com/acme/app/main,ro",
                      collect["args"])

    def test_host_arguments_apply_to_both_containers(self):
        self.prepare()
        self.assertIn("--log-driver=none", self.calls("collect")[0]["args"])
        self.assertIn("--log-driver=none", self.calls("prepare")[0]["args"])

    def test_only_tracked_dependency_files_are_prepared(self):
        (self.clone / "untracked.nix").write_text("{ }\n")
        result = self.prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.prepared_files(), ["flake.lock", "flake.nix", "go.mod", "sub/default.nix"])

    def test_dependency_files_of_checked_out_submodules_are_prepared(self):
        self.add_submodule("lib", {"go.mod": "module lib\n"})
        result = self.prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("lib/go.mod", self.prepared_files())

    def test_checked_out_submodules_that_are_not_active_are_prepared(self):
        self.add_submodule("lib", {"go.mod": "module lib\n"})
        # chelly handoff の clone は submodule を init せずに check out する。
        subprocess.run(["git", "-C", str(self.clone), "config", "--remove-section", "submodule.lib"], check=True)
        result = self.prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("lib/go.mod", self.prepared_files())

    def test_submodules_that_are_not_checked_out_are_skipped(self):
        subprocess.run(["git", "-C", str(self.clone), "update-index", "--add", "--cacheinfo",
                        "160000,4b825dc642cb6eb9a060e54bf8d69288fbee4904,lib"], check=True)
        result = self.prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.prepared_files(), ["flake.lock", "flake.nix", "go.mod", "sub/default.nix"])

    def test_collected_files_are_handed_to_the_preparation_script(self):
        result = self.prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        [prep] = self.calls("prepare")
        self.assertIn("--volume=chelly-prepare-nix:/nix", prep["args"])
        self.assertEqual(prep["args"][prep["args"].index("-c") + 1], SCRIPT.read_text())

    def test_preparation_has_no_clone_agent_state_or_default_env_file(self):
        self.prepare()
        [prep] = self.calls("prepare")
        joined = " ".join(prep["args"])
        self.assertNotIn("subpath=", joined)
        self.assertNotIn("claude-state", joined)
        self.assertNotIn("codex-state", joined)
        self.assertNotIn("--env-file", joined)

    def test_only_preparation_receives_explicit_env_files_in_order(self):
        files = ["--env-file=/run/first", "--env-file=/run/second file"]
        self.env["CHELLY_PREPARE_RUN_ARGS"] += "\n" + "\n".join(files)
        result = self.relayed()
        self.assertEqual(result.returncode, 0, result.stderr)
        for label in ("collect", "relay", "prepare"):
            [call] = self.calls(label)
            actual = [arg for arg in call["args"] if arg.startswith("--env-file=")]
            self.assertEqual(actual, files if label == "prepare" else [], label)

    def test_every_mounted_clone_is_prepared_once(self):
        self.make_clone("github.com/acme/lib/topic", {"package-lock.json": "{}\n"})
        clones = "github.com/acme/app/main,github.com/acme/lib/topic,github.com/acme/app/main"
        result = self.prepare(extra_env={"CHELLY_RUN_CLONES": clones})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.calls("prepare")), 2)

    def test_a_run_without_clones_skips_preparation(self):
        result = self.prepare(extra_env={"CHELLY_RUN_CLONES": ""})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("collect"), [])

    def test_clones_without_their_volume_are_refused(self):
        result = self.prepare(extra_env={"CHELLY_HANDOFF_VOLUME": ""})
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.calls("collect"), [])

    def test_clone_without_dependency_files_skips_preparation(self):
        self.make_clone("github.com/acme/docs/main", {"README.md": "x\n"})
        result = self.prepare(extra_env={"CHELLY_RUN_CLONES": "github.com/acme/docs/main"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("prepare"), [])

    def test_failed_preparation_fails_the_hook(self):
        result = self.prepare(extra_env={"PREPARE_STATUS": "3"})
        self.assertEqual(result.returncode, 1)

    def test_preparation_output_reaches_stderr_while_it_runs(self):
        started = self.root / "started"
        env = dict(self.env, PREPARE_SLEEP=str(started))
        with subprocess.Popen(["python3", str(PREPARE)], env=env, cwd=self.clone, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
            try:
                seen = read_until(process.stderr, b"prepare stderr", timeout=10)
            finally:
                process.terminate()
                process.wait(timeout=10)
            stdout = process.stdout.read()
        self.assertIn(b"prepare stdout", seen)
        self.assertEqual(stdout, b"")

    def test_each_clone_reports_its_stages_before_the_preparation_output(self):
        result = self.prepare()
        lines = result.stderr.splitlines()
        project = "github.com/acme/app/main"
        self.assertLess(lines.index(f"chelly-prepare: collecting dependency files of {project}"),
                        lines.index(f"chelly-prepare: preparing {project}"))
        self.assertLess(lines.index(f"chelly-prepare: preparing {project}"), lines.index("prepare stdout"))

    def test_failed_preparation_shows_its_output_once(self):
        result = self.prepare(extra_env={"PREPARE_STATUS": "3"})
        self.assertEqual(result.stderr.count("prepare stdout"), 1)
        self.assertEqual(result.stdout, "")

    def relayed(self):
        token = self.root / "token"
        token.write_text("secret-token\n")
        extra = {"CHELLY_PREPARE_NPM_TOKEN_FILE": str(token), "CHELLY_PREPARE_NPM_HOST": "npm.pkg.github.com"}
        return self.prepare(extra_env=extra)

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
        started = self.root / "started"
        env = dict(self.env, CHELLY_PREPARE_NPM_TOKEN_FILE=str(token), PREPARE_SLEEP=str(started))
        process = subprocess.Popen(["python3", str(PREPARE)], env=env, cwd=self.clone,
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

    def test_preparation_runs_on_the_isolated_network_without_a_relay_too(self):
        self.prepare()
        [prep] = self.calls("prepare")
        self.assertIn("--network=chelly-prepare", prep["args"])

    def egress_env(self):
        return {
            "CHELLY_PREPARE_NETWORK": "chelly-egress-prepare",
            "CHELLY_PREPARE_RELAY_NETWORKS": "chelly-egress",
        }

    def test_preparation_joins_the_configured_network(self):
        result = self.prepare(extra_env=self.egress_env())
        self.assertEqual(result.returncode, 0, result.stderr)
        [prep] = self.calls("prepare")
        self.assertIn("--network=chelly-egress-prepare", prep["args"])

    def test_relay_reaches_its_upstream_through_the_configured_networks(self):
        token = self.root / "token"
        token.write_text("secret-token\n")
        self.prepare(extra_env=dict(self.egress_env(), CHELLY_PREPARE_NPM_TOKEN_FILE=str(token)))
        [relay] = self.calls("relay")
        [prep] = self.calls("prepare")
        networks = lambda call: [a for a in call["args"] if a.startswith("--network=")]
        self.assertEqual(networks(relay), ["--network=chelly-egress", "--network=chelly-egress-prepare"])
        self.assertEqual(networks(prep), ["--network=chelly-egress-prepare"])

    def test_symlinks_are_not_collected(self):
        (self.clone / "link.nix").symlink_to("/etc/passwd")
        subprocess.run(["git", "-C", str(self.clone), "add", "link.nix"], check=True)
        result = self.prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("link.nix", self.prepared_files())

class PrepareScriptTest(unittest.TestCase):
    def setUp(self):
        test_tmp = Path(os.environ.get("TEST_TMPDIR", Path.cwd() / ".test-tmp"))
        test_tmp.mkdir(parents=True, exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(dir=test_tmp)
        self.cache = Path(self.temporary.name)

    def tearDown(self):
        self.temporary.cleanup()

    def test_prepared_set_returns_without_waiting_for_another_preparation(self):
        digest = "a" * 64
        (self.cache / "prepared").mkdir()
        (self.cache / "prepared" / digest).touch()
        with open(self.cache / ".lock", "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            result = subprocess.run(
                ["bash", str(SCRIPT), digest],
                env={"PATH": os.environ["PATH"], "CHELLY_PREPARE_CACHE": str(self.cache)},
                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10,
            )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_waiting_for_another_preparation_is_reported(self):
        with open(self.cache / ".lock", "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            with subprocess.Popen(["bash", str(SCRIPT), "a" * 64],
                                  env={"PATH": os.environ["PATH"], "CHELLY_PREPARE_CACHE": str(self.cache)},
                                  stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                  stderr=subprocess.PIPE) as process:
                try:
                    seen = read_until(process.stderr, b"\n", timeout=10)
                finally:
                    process.terminate()
                    process.wait(timeout=10)
        self.assertEqual(seen, b"chelly-prepare: waiting for another preparation to finish\n")


def read_until(stream, needle, timeout):
    seen = b""
    deadline = time.time() + timeout
    while needle not in seen:
        remaining = deadline - time.time()
        if remaining <= 0 or not select.select([stream], [], [], remaining)[0]:
            break
        chunk = os.read(stream.fileno(), 4096)
        if not chunk:
            break
        seen += chunk
    return seen


if __name__ == "__main__":
    unittest.main()
