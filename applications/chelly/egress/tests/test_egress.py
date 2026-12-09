import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


EGRESS = Path(__file__).parents[1] / "egress.py"

FAKE_PODMAN = f"#!{sys.executable}\n" + r"""import json, os, sys
args = sys.argv[1:]
log, state_path = os.environ["PODMAN_LOG"], os.environ["PODMAN_STATE"]
calls = json.load(open(log)) if os.path.exists(log) else []
calls.append({"args": args, "config": os.environ.get("CHELLY_EGRESS_PROXY_CONFIG")})
json.dump(calls, open(log, "w"))
state = json.load(open(state_path))
def save():
    json.dump(state, open(state_path, "w"))
def option(name):
    return next(a.split("=", 1)[1] for a in args if a.startswith(f"--{name}="))
if args[:2] == ["network", "exists"]:
    sys.exit(0 if args[2] in state["networks"] else 1)
if args[:2] == ["network", "create"]:
    state["networks"].append(args[-1]); save(); sys.exit(0)
if args[:2] == ["container", "inspect"]:
    container = state["containers"].get(args[-1])
    if container is None:
        sys.exit(125)
    print(f'{container["label"]} {"true" if container["running"] else "false"}')
    sys.exit(0)
if args[:1] == ["exec"]:
    probes = state.setdefault("probes", 0) + 1
    state["probes"] = probes; save()
    sys.exit(0 if probes > int(os.environ.get("PROXY_STARTING", "0")) else 1)
if args[:1] == ["start"]:
    state["containers"][args[-1]]["running"] = True; save(); sys.exit(0)
if args[:2] == ["rm", "--force"]:
    state["containers"].pop(args[-1], None); save(); sys.exit(0)
if args[:1] == ["run"] and "--detach" in args:
    if option("name") in os.environ.get("PODMAN_FAIL", "").split():
        sys.exit(125)
    state["containers"][option("name")] = {"label": option("label").split("=", 1)[1], "running": True}
    save(); sys.exit(0)
sys.exit(0)
"""

SPEC = {
    "external": "chelly-egress",
    "default": "daily",
    "profiles": {
        "daily": {"network": "chelly-egress-daily", "subnet": "10.89.200.0/24", "proxy": "10.89.200.2",
                  "mirrors": True, "agent": True},
        "restricted": {"network": "chelly-egress-restricted", "subnet": "10.89.201.0/24",
                       "proxy": "10.89.201.2", "mirrors": False, "agent": True},
        "prepare": {"network": "chelly-egress-prepare", "subnet": "10.89.203.0/24",
                    "proxy": "10.89.203.2", "mirrors": False, "agent": False},
    },
    "proxy": {"name": "chelly-egress-proxy", "image": "squid:pinned", "config": "http_port 3128\n"},
    "mirror": {"image": "registry:pinned", "volume": "chelly-egress-mirror",
               "upstreams": {"chelly-egress-docker": "https://registry-1.docker.io"}},
}
NETWORKS = ["chelly-egress", "chelly-egress-daily", "chelly-egress-restricted", "chelly-egress-prepare"]
SERVICES = ["chelly-egress-proxy", "chelly-egress-docker"]


class EgressTest(unittest.TestCase):
    def setUp(self):
        test_tmp = Path(os.environ.get("TEST_TMPDIR", Path.cwd() / ".test-tmp"))
        test_tmp.mkdir(parents=True, exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(dir=test_tmp)
        self.root = Path(self.temporary.name)
        self.podman = self.root / "podman"
        self.podman.write_text(FAKE_PODMAN)
        self.podman.chmod(0o755)
        self.spec = self.root / "spec.json"
        self.spec.write_text(json.dumps(SPEC))
        self.log = self.root / "podman.json"
        self.state = self.root / "state.json"
        self.state.write_text(json.dumps({"networks": [], "containers": {}}))
        self.env = {
            "PATH": os.environ["PATH"],
            "TMPDIR": str(self.root),
            "CHELLY_EGRESS_PODMAN": str(self.podman),
            "CHELLY_EGRESS_SPEC": str(self.spec),
            "PODMAN_LOG": str(self.log),
            "PODMAN_STATE": str(self.state),
        }

    def tearDown(self):
        self.temporary.cleanup()

    def egress(self, *args, profile=None, check=True, **env):
        if self.log.exists():
            self.log.unlink()
        environment = dict(self.env, **env)
        if profile is not None:
            environment["CHELLY_AGENT_PROFILE"] = profile
        return subprocess.run(
            [sys.executable, str(EGRESS), *args], env=environment, stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=check,
        )

    def calls(self):
        return json.loads(self.log.read_text()) if self.log.exists() else []

    def last(self):
        return self.calls()[-1]["args"]

    def runs_of(self, name):
        return [c for c in self.calls() if c["args"][:1] == ["run"] and f"--name={name}" in c["args"]]

    def current(self):
        return json.loads(self.state.read_text())

    def test_other_subcommands_pass_through_without_touching_the_proxy(self):
        self.egress("build", "--file=Dockerfile", ".")
        self.egress("image", "exists", "chelly")
        self.assertEqual([c["args"] for c in self.calls()], [["image", "exists", "chelly"]])
        self.assertEqual(self.current(), {"networks": [], "containers": {}})

    def test_run_without_profile_joins_the_default_profile_network(self):
        self.egress("run", "--rm", "chelly", "claude")
        self.assertEqual(self.last(), ["run", "--network=chelly-egress-daily", "--rm", "chelly", "claude"])

    def test_run_joins_the_chosen_profile_network(self):
        self.egress("run", "--rm", "chelly", profile="restricted")
        self.assertEqual(self.last(), ["run", "--network=chelly-egress-restricted", "--rm", "chelly"])

    def test_unknown_profile_does_not_start_the_agent(self):
        result = self.egress("run", "chelly", profile="web", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"web", result.stderr)
        self.assertEqual(self.runs_of("chelly"), [])
        self.assertFalse(any(c["args"][:1] == ["run"] for c in self.calls()))

    def test_agents_cannot_join_a_network_kept_for_other_containers(self):
        result = self.egress("run", "chelly", profile="prepare", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"prepare", result.stderr)
        self.assertFalse(any(c["args"][:1] == ["run"] for c in self.calls()))

    def test_setup_readies_the_networks_and_the_proxy_without_running_anything_else(self):
        self.egress("--setup", PROXY_STARTING="2")
        state = self.current()
        self.assertEqual(sorted(state["networks"]), sorted(NETWORKS))
        self.assertEqual(sorted(state["containers"]), sorted(SERVICES))
        self.assertEqual(len([c for c in self.calls() if c["args"][:1] == ["exec"]]), 3)
        self.assertFalse(any(c["args"][:1] == ["run"] and "--detach" not in c["args"] for c in self.calls()))
        self.assertIn("--internal", next(c["args"] for c in self.calls()
                                         if c["args"][:2] == ["network", "create"] and c["args"][-1] == "chelly-egress-prepare"))

    def test_first_run_creates_the_networks_and_the_services(self):
        self.egress("run", "chelly")
        state = self.current()
        self.assertEqual(sorted(state["networks"]), sorted(NETWORKS))
        self.assertEqual(sorted(state["containers"]), sorted(SERVICES))
        creates = {c["args"][-1]: c["args"] for c in self.calls() if c["args"][:2] == ["network", "create"]}
        self.assertIn("--opt=isolate=strict", creates["chelly-egress"])
        self.assertNotIn("--internal", creates["chelly-egress"])
        self.assertIn("--internal", creates["chelly-egress-daily"])
        self.assertIn("--subnet=10.89.201.0/24", creates["chelly-egress-restricted"])

    def test_proxy_listens_on_a_fixed_address_in_every_profile_network(self):
        self.egress("run", "chelly")
        [proxy] = self.runs_of("chelly-egress-proxy")
        self.assertIn("--network=chelly-egress", proxy["args"])
        self.assertIn("--network=chelly-egress-daily:ip=10.89.200.2", proxy["args"])
        self.assertIn("--network=chelly-egress-restricted:ip=10.89.201.2", proxy["args"])
        self.assertIn("--network=chelly-egress-prepare:ip=10.89.203.2", proxy["args"])
        # 設定は引数ではなく環境変数で渡し、agent が書ける場所を経由しない。
        self.assertEqual(proxy["config"], "http_port 3128\n")
        self.assertIn("squid:pinned", proxy["args"])

    def test_mirrors_join_only_the_profiles_that_pull_images(self):
        self.egress("run", "chelly")
        [mirror] = self.runs_of("chelly-egress-docker")
        networks = [a for a in mirror["args"] if a.startswith("--network=")]
        self.assertEqual(networks, ["--network=chelly-egress", "--network=chelly-egress-daily"])
        self.assertIn("--env=REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io", mirror["args"])
        self.assertIn("--volume=chelly-egress-mirror:/var/lib/registry", mirror["args"])

    def test_running_services_with_the_same_spec_are_left_alone(self):
        self.egress("run", "chelly")
        self.egress("run", "chelly")
        self.assertEqual(self.runs_of("chelly-egress-proxy"), [])
        self.assertFalse(any(c["args"][:1] in (["rm"], ["start"]) for c in self.calls()))
        self.assertFalse(any(c["args"][:2] == ["network", "create"] for c in self.calls()))

    def test_stopped_services_are_started_again(self):
        self.egress("run", "chelly")
        state = self.current()
        state["containers"]["chelly-egress-proxy"]["running"] = False
        self.state.write_text(json.dumps(state))
        self.egress("run", "chelly")
        self.assertIn(["start", "chelly-egress-proxy"], [c["args"] for c in self.calls()])
        self.assertEqual(self.runs_of("chelly-egress-proxy"), [])

    def test_changed_spec_replaces_the_service(self):
        self.egress("run", "chelly")
        spec = json.loads(self.spec.read_text())
        spec["proxy"]["config"] = "http_port 3129\n"
        self.spec.write_text(json.dumps(spec))
        self.egress("run", "chelly")
        args = [c["args"] for c in self.calls()]
        self.assertIn(["rm", "--force", "--time=0", "chelly-egress-proxy"], args)
        self.assertEqual(len(self.runs_of("chelly-egress-proxy")), 1)
        self.assertEqual(self.runs_of("chelly-egress-docker"), [])

    def test_agent_waits_until_the_proxy_listens(self):
        self.egress("run", "chelly", PROXY_STARTING="3")
        probes = [c["args"] for c in self.calls() if c["args"][:1] == ["exec"]]
        self.assertEqual(len(probes), 4)
        self.assertIn("chelly-egress-proxy", probes[0])
        self.assertIn("10.89.200.2/3128", probes[0][-1])
        self.assertEqual(self.last(), ["run", "--network=chelly-egress-daily", "chelly"])

    def test_agent_does_not_start_when_the_proxy_cannot(self):
        result = self.egress("run", "chelly", check=False, PODMAN_FAIL="chelly-egress-proxy")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"chelly-egress-proxy", result.stderr)
        self.assertNotIn(["run", "--network=chelly-egress-daily", "chelly"], [c["args"] for c in self.calls()])


if __name__ == "__main__":
    unittest.main()
