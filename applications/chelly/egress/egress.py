import fcntl
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time

LABEL = "chelly-egress"
# 設定は環境変数で渡し、agent が書ける場所 (VM に共有した領域や volume) を経由しない。
PROXY_SCRIPT = (
    'printf "%s" "$CHELLY_EGRESS_PROXY_CONFIG" >/etc/squid/squid.conf'
    " && exec entrypoint.sh -f /etc/squid/squid.conf -NYC"
)
# guest の / が tmpfs の VM でも、記録を guest のメモリに積み続けない。
LOG_ARGS = ["--log-driver=k8s-file", "--log-opt=max-size=10mb"]


def fail(message):
    print(f"chelly: {message}", file=sys.stderr)
    sys.exit(1)


class Podman:
    def __init__(self, path):
        self.path = path

    def __call__(self, *args, env=None):
        return subprocess.run([self.path, *args], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, env=env, text=True)

    def check(self, what, *args, env=None):
        result = self(*args, env=env)
        if result.returncode != 0:
            fail(f"cannot {what}: {result.stderr.strip()}")
        return result


def ensure_networks(podman, spec):
    wanted = {spec["external"]: ["--opt=isolate=strict"]}
    for profile in spec["profiles"].values():
        wanted[profile["network"]] = ["--internal", f"--subnet={profile['subnet']}"]
    for name, options in wanted.items():
        if podman("network", "exists", name).returncode != 0:
            podman.check(f"create network {name}", "network", "create", *options, name)


def services(spec):
    profiles = spec["profiles"].values()
    proxy = spec["proxy"]
    yield proxy["name"], [
        f"--network={spec['external']}",
        *(f"--network={p['network']}:ip={p['proxy']}" for p in profiles),
        "--env=CHELLY_EGRESS_PROXY_CONFIG", "--entrypoint=sh", proxy["image"], "-c", PROXY_SCRIPT,
    ], {"CHELLY_EGRESS_PROXY_CONFIG": proxy["config"]}
    mirror = spec["mirror"]
    for name, upstream in mirror["upstreams"].items():
        yield name, [
            f"--network={spec['external']}",
            *(f"--network={p['network']}" for p in profiles if p["mirrors"]),
            f"--volume={mirror['volume']}:/var/lib/registry",
            f"--env=REGISTRY_PROXY_REMOTEURL={upstream}",
            f"--env=REGISTRY_STORAGE_FILESYSTEM_ROOTDIRECTORY=/var/lib/registry/{name}",
            mirror["image"],
        ], {}


def ensure_service(podman, name, args, env):
    digest = hashlib.sha256(json.dumps([args, env], sort_keys=True).encode()).hexdigest()
    found = podman("container", "inspect", "--format",
                   f'{{{{index .Config.Labels "{LABEL}"}}}} {{{{.State.Running}}}}', name)
    if found.returncode == 0:
        label, running = found.stdout.split()
        if label == digest:
            if running != "true":
                podman.check(f"start {name}", "start", name)
            return
        # 動いている agent の接続は切れるが、address は固定なので次の接続から新しい設定で通る。
        podman.check(f"replace {name}", "rm", "--force", "--time=0", name)
    podman.check(f"start {name}", "run", "--detach", f"--name={name}", f"--label={LABEL}={digest}",
                 *LOG_ARGS, *args, env=dict(os.environ, **env))


def wait_for_proxy(podman, spec):
    """squid が待ち受けるまで待つ。起こした直後の agent の接続が拒否されないようにする。"""
    address = next(iter(spec["profiles"].values()))["proxy"]
    for _ in range(100):
        # agent の network には VM から入れないので、proxy のコンテナの中から自分の待ち受けにつなぐ。
        if podman("exec", spec["proxy"]["name"], "bash", "-c",
                  f"exec 3<>/dev/tcp/{address}/3128").returncode == 0:
            return
        time.sleep(0.1)
    fail(f"{spec['proxy']['name']} does not listen on {address}:3128")


def setup(podman, spec):
    # 同時に起動した chelly が同じ network やコンテナを作り合わないようにする。
    with open(os.path.join(tempfile.gettempdir(), f"chelly-egress-{os.getuid()}.lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        ensure_networks(podman, spec)
        for service in services(spec):
            ensure_service(podman, *service)
        wait_for_proxy(podman, spec)


def main(argv):
    podman = Podman(os.environ.pop("CHELLY_EGRESS_PODMAN"))
    with open(os.environ.pop("CHELLY_EGRESS_SPEC")) as file:
        spec = json.load(file)
    if argv == ["--setup"]:
        setup(podman, spec)
        return
    if argv[:1] != ["run"]:
        os.execv(podman.path, [podman.path, *argv])
    name = os.environ.get("CHELLY_AGENT_PROFILE") or spec["default"]
    profile = spec["profiles"].get(name)
    if profile is None or not profile["agent"]:
        fail(f"profile '{name}' has no network to restrict its egress")
    setup(podman, spec)
    os.execv(podman.path, [podman.path, "run", f"--network={profile['network']}", *argv[1:]])


if __name__ == "__main__":
    main(sys.argv[1:])
