import hashlib
import io
import os
import signal
import sys
import tarfile
from pathlib import Path, PurePosixPath
import subprocess

GHQ = "/home/warashi/ghq/"
# 既定では、準備と中継は agent のいない isolate=strict の network にだけつなぐ。中継を internal
# network に分けると、そちらの aardvark が外の名前に NXDOMAIN を返し、準備が名前を引けなくなる。
NETWORK = "chelly-prepare"
RELAY_IMAGE = "docker.io/library/nginx:alpine"
# token は環境変数で受け、引数に出さない。
RELAY_SCRIPT = r"""cat >/etc/nginx/nginx.conf <<EOF
events {}
http { server { listen 8080; location / {
  proxy_set_header Authorization "Bearer $CHELLY_NPM_TOKEN";
  proxy_set_header Host $CHELLY_NPM_HOST;
  proxy_ssl_server_name on;
  proxy_pass https://$CHELLY_NPM_HOST;
} } }
EOF
exec nginx -g 'daemon off;'
"""


def fail(message):
    print(f"chelly: {message}", file=sys.stderr)
    sys.exit(1)


class Config:
    def __init__(self, env):
        self.podman = env.pop("CHELLY_PREPARE_PODMAN")
        self.workspaces = Path(env.pop("CHELLY_PREPARE_WORKSPACES"))
        self.collect = Path(env.pop("CHELLY_PREPARE_COLLECT")).read_text()
        self.script = Path(env.pop("CHELLY_PREPARE_SCRIPT")).read_text()
        self.run_args = [a for a in env.pop("CHELLY_PREPARE_RUN_ARGS").split("\n") if a]
        self.host_args = [a for a in env.pop("CHELLY_PREPARE_HOST_ARGS", "").split("\n") if a]
        self.image = env.pop("CHELLY_PREPARE_IMAGE", "chelly:latest")
        self.npm_token_file = env.pop("CHELLY_PREPARE_NPM_TOKEN_FILE", "")
        self.npm_host = env.pop("CHELLY_PREPARE_NPM_HOST", "npm.pkg.github.com")
        self.network = env.pop("CHELLY_PREPARE_NETWORK", NETWORK)
        self.relay_networks = [n for n in env.pop("CHELLY_PREPARE_RELAY_NETWORKS", "").split("\n") if n]


def clone_of(path, root):
    try:
        relative = path.relative_to(root)
    except ValueError:
        return None
    current = root
    for part in relative.parts:
        current = current / part
        if (current / ".git").exists():
            return current
    return None


def sources(config):
    root = config.workspaces.resolve()
    found = []
    candidates = [Path.cwd().resolve()]
    for mount in filter(None, os.environ.get("CHELLY_RUN_MOUNTS", "").split(",")):
        source, _, rest = mount.partition(":")
        if source.startswith("/") and rest.startswith(GHQ):
            candidates.append(Path(source).resolve())
    for candidate in candidates:
        clone = clone_of(candidate, root)
        if clone and clone not in found:
            found.append(clone)
    return [(clone, clone.relative_to(root).as_posix()) for clone in found]


def read_set(data):
    files = {}
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        for member in archive:
            name = PurePosixPath(member.name)
            if not member.isfile() or name.is_absolute() or ".." in name.parts:
                fail(f"unexpected entry in collected files: {member.name}")
            files[name.as_posix()] = archive.extractfile(member).read()
    return dict(sorted(files.items()))


def digest(files):
    h = hashlib.sha256()
    for name, content in files.items():
        for part in (name.encode(), content):
            h.update(len(part).to_bytes(8, "big"))
            h.update(part)
    return h.hexdigest()


def write_set(files):
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w", format=tarfile.PAX_FORMAT) as archive:
        for name, content in files.items():
            info = tarfile.TarInfo(name)
            info.size = len(content)
            info.mode = 0o644
            archive.addfile(info, io.BytesIO(content))
    return buffer.getvalue()


def report(message):
    print(f"chelly-prepare: {message}", file=sys.stderr, flush=True)


def collect(config, clone):
    result = subprocess.run(
        [config.podman, "run", "--rm", "--pull=never", "--network=none", "--userns=keep-id",
         "--label=chelly-prepare=collect", *config.host_args, "--workdir=/src", f"--volume={clone}:/src:ro",
         "--entrypoint=bash", config.image, "-c", config.collect],
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
    )
    if result.returncode != 0:
        fail(f"cannot collect dependency files from {clone}")
    return read_set(result.stdout)


def podman(config, *args, env=None):
    return subprocess.run([config.podman, *args], stdin=subprocess.DEVNULL,
                          stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, env=env)


# egress を使うときは、agent の profile の pre_run で先に走る chelly-egress-setup が network を作る。
def ensure_network(config):
    if podman(config, "network", "exists", config.network).returncode != 0:
        created = podman(config, "network", "create", "--opt=isolate=strict", config.network)
        if created.returncode != 0:
            fail(f"cannot create network {config.network}: {created.stderr.decode(errors='replace').strip()}")


def start_relay(config):
    token = Path(config.npm_token_file).read_text().strip()
    name = f"chelly-prepare-relay-{os.getpid()}"
    started = podman(
        config, "run", "--detach", "--rm", "--pull=missing", f"--name={name}",
        "--label=chelly-prepare=relay", *config.host_args,
        *(f"--network={n}" for n in config.relay_networks), f"--network={config.network}",
        # この入口が kill -9 などで後始末できなくても、token を持つ中継を残し続けない。
        "--timeout=3600",
        "--env=CHELLY_NPM_TOKEN", f"--env=CHELLY_NPM_HOST={config.npm_host}",
        "--entrypoint=sh", RELAY_IMAGE, "-c", RELAY_SCRIPT,
        env=dict(os.environ, CHELLY_NPM_TOKEN=token),
    )
    if started.returncode != 0:
        fail(f"cannot start the npm relay: {started.stderr.decode(errors='replace').strip()}")
    return name, [
        f"--env=CHELLY_PREPARE_NPM_RELAY=http://{name}:8080/",
        f"--env=CHELLY_PREPARE_NPM_HOST={config.npm_host}",
    ]


def prepare(config, project, files):
    ensure_network(config)
    relay, relay_args = start_relay(config) if config.npm_token_file else (None, [])
    try:
        result = subprocess.run(
            [config.podman, "run", "--rm", "--pull=never", "--interactive",
             "--label=chelly-prepare=prepare", *config.host_args, *config.run_args,
             f"--network={config.network}", *relay_args,
             "--entrypoint=bash", config.image, "-c", config.script, "chelly-prepare", digest(files)],
            # stdout は chelly の後に起動するコンテナのものなので、準備の出力は stderr に流す。
            input=write_set(files), stdout=sys.stderr,
        )
    finally:
        if relay:
            podman(config, "rm", "--force", "--time=0", relay)
    if result.returncode != 0:
        fail(f"preparation for {project} failed")


def main(argv):
    if argv:
        fail("usage: chelly-prepare (run as a pre_run command of chelly)")
    config = Config(os.environ)
    # 端末を閉じたときや外から止められたときも、finally で中継を消してから終わる。
    for number in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, lambda received, _frame: sys.exit(128 + received))
    for clone, project in sources(config):
        report(f"collecting dependency files of {project}")
        files = collect(config, clone)
        if files:
            report(f"preparing {project}")
            prepare(config, project, files)

if __name__ == "__main__":
    main(sys.argv[1:])
