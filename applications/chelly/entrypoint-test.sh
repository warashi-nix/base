#!/bin/sh

set -eu

dockerfile="$1"
work="$2"
real_nix="$3"
system="$4"
entrypoint="${work}/chelly-entrypoint"

mkdir -p "${work}"
extract_file() {
	awk -v target="$1" '
    $1 == "COPY" && $NF == target {
      found = 1
      next
    }
    found && /^EOF$/ {
      exit
    }
    found {
      print
    }
  ' "${dockerfile}" >"$2"
	test -s "$2"
}

extract_file /home/warashi/.local/bin/chelly-entrypoint "${entrypoint}"
extract_file /home/warashi/.local/bin/chelly-apply-agent-config "${work}/chelly-apply-agent-config"
chmod +x "${work}/chelly-apply-agent-config"
chmod +x "${entrypoint}"

# agent が書ける ~/.claude の volume ではなく image の managed settings で、外へ出る機能を止める。
extract_file /etc/claude-code/managed-settings.json "${work}/managed-settings.json"
jq -e '
  (.permissions.deny | index("WebFetch")) != null
  and (.permissions.deny | index("WebSearch")) != null
  and .disableClaudeAiConnectors == true
  and .enableArtifact == false
  and .env.DISABLE_AUTOUPDATER == "1"
' "${work}/managed-settings.json" >/dev/null

expect_output() {
	if [ "$(cat "$1")" != "$2" ]; then
		printf 'Unexpected output in %s; expected:\n%s\nActual:\n' "$1" "$2" >&2
		cat "$1" >&2
		exit 1
	fi
}

make_agent() {
	cat >"$1/agent" <<'EOF'
#!/bin/sh
printf 'ACP response'
for argument in "$@"; do
  printf ' <%s>' "${argument}"
done
printf '\n'
EOF
	chmod +x "$1/agent"
}

run_mock_case() {
	name="$1"
	expected_stdout="$2"
	expected_stderr="$3"
	shift 3
	case_dir="${work}/${name}"
	mkdir -p "${case_dir}/bin" "${case_dir}/home"
	if [ "${name}" != no-flake ]; then
		printf '%s\n' "${name}" >"${case_dir}/flake.nix"
	fi
	make_agent "${case_dir}/bin"
	if [ "${name}" = shell-nix ] || [ "${name}" = broken-shell-nix ]; then
		touch "${case_dir}/shell.nix"
	fi

	cat >"${case_dir}/bin/nix" <<EOF
#!/bin/sh
case "\$1" in
  config) printf '%s\n' "${system}" ;;
  eval)
    case "\$(cat flake.nix)" in
      absent | shell-nix) printf '%s\n' none ;;
      broken | broken-shell-nix) echo 'error: broken flake' >&2; exit 1 ;;
      *) printf '%s\n' derivation ;;
    esac
    ;;
  develop)
    printf 'develop'
    for argument in "\$@"; do
      printf ' <%s>' "\${argument}"
    done
    printf '\n'
    ;;
esac
EOF
	cat >"${case_dir}/bin/nix-shell" <<'EOF'
#!/bin/sh
printf 'nix-shell '
[ "$1" = --run ] && exec sh -c "$2"
EOF
	chmod +x "${case_dir}/bin/nix" "${case_dir}/bin/nix-shell"

	(
		cd "${case_dir}"
		HOME="${case_dir}/home" PATH="${case_dir}/bin:${PATH}" \
			"${entrypoint}" "$@"
	) >"${case_dir}/stdout" 2>"${case_dir}/stderr"
	expect_output "${case_dir}/stdout" "${expected_stdout}"
	expect_output "${case_dir}/stderr" "${expected_stderr}"
}

run_mock_case no-flake "ACP response <one two> <three*>" "" agent "one two" 'three*'
run_mock_case absent "ACP response <one two> <three*>" "" agent "one two" 'three*'
run_mock_case broken "ACP response <one>" \
	"error: broken flake
chelly: unable to evaluate default development environment; starting without it" \
	agent one
run_mock_case shell-nix "nix-shell ACP response <A=it's a (chelly)> <one two> <three*>" "" \
	agent "A=it's a (chelly)" "one two" 'three*'
run_mock_case broken-shell-nix "nix-shell ACP response <one> <two>" \
	"error: broken flake
chelly: unable to evaluate default development environment; starting without it" \
	agent one two

run_real_case() {
	name="$1"
	flake="$2"
	expected_stdout="$3"
	expect_diagnostic="$4"
	case_dir="${work}/real-${name}"
	# flake を専用の subdirectory に置くのは、実 nix が flake の directory 全体を
	# source として store に写すため。bin / home / store と同居させると、書きかけの
	# store まで source に含まれる。
	mkdir -p "${case_dir}/bin" "${case_dir}/home" "${case_dir}/flake"
	printf '%s\n' "${flake}" >"${case_dir}/flake/flake.nix"
	make_agent "${case_dir}/bin"
	cat >"${case_dir}/bin/nix" <<EOF
#!/bin/sh
case "\$1" in
  config) printf '%s\n' "${system}" ;;
  develop)
    printf 'develop'
    for argument in "\$@"; do
      printf ' <%s>' "\${argument}"
    done
    printf '\n'
    ;;
  # store を明示するのは、sandbox 内で /nix/store に書けないときの既定の振る舞いが
  # OS で違うため。Linux は \$HOME 配下の chroot store に切り替わるが、darwin は
  # daemon socket を触ろうとして sandbox に拒まれる。
  *) exec "${real_nix}" --extra-experimental-features "nix-command flakes" --store "${case_dir}/store" "\$@" ;;
esac
EOF
	chmod +x "${case_dir}/bin/nix"

	(
		cd "${case_dir}/flake"
		HOME="${case_dir}/home" PATH="${case_dir}/bin:${PATH}" \
			"${entrypoint}" agent "one two" 'three*'
	) >"${case_dir}/stdout" 2>"${case_dir}/stderr"
	# 実 nix の失敗理由は stderr にしか出ないので、stdout の不一致時に併せて示す。
	if [ "$(cat "${case_dir}/stdout")" != "${expected_stdout}" ]; then
		printf 'stderr of %s:\n' "${case_dir}" >&2
		cat "${case_dir}/stderr" >&2
	fi
	expect_output "${case_dir}/stdout" "${expected_stdout}"
	if [ -n "${expect_diagnostic}" ]; then
		case "$(cat "${case_dir}/stderr")" in
		*"${expect_diagnostic}"*) ;;
		*)
			printf 'Missing diagnostic %s in %s:\n' "${expect_diagnostic}" "${case_dir}" >&2
			cat "${case_dir}/stderr" >&2
			exit 1
			;;
		esac
	else
		case "$(cat "${case_dir}/stderr")" in
		*"unable to evaluate default development environment"*) exit 1 ;;
		esac
	fi
}

derivation='builtins.derivation { name = "entrypoint-test"; system = "'"${system}"'"; builder = "/bin/sh"; }'
run_real_case devshell \
	"{ outputs = { self }: { devShells.\"${system}\".default = ${derivation}; devShell.\"${system}\" = throw \"legacy must not win\"; }; }" \
	"develop <develop> <--accept-flake-config> <--command> <agent> <one two> <three*>" ""
run_real_case legacy-devshell \
	"{ outputs = { self }: { devShell.\"${system}\" = ${derivation}; packages.\"${system}\".default = throw \"package must not win\"; }; }" \
	"develop <develop> <--accept-flake-config> <--command> <agent> <one two> <three*>" ""
run_real_case package \
	"{ outputs = { self }: { packages.\"${system}\".default = ${derivation}; defaultPackage.\"${system}\" = throw \"legacy package must not win\"; }; }" \
	"develop <develop> <--accept-flake-config> <--command> <agent> <one two> <three*>" ""
run_real_case default-package \
	"{ outputs = { self }: { defaultPackage.\"${system}\" = ${derivation}; }; }" \
	"develop <develop> <--accept-flake-config> <--command> <agent> <one two> <three*>" ""
run_real_case absent "{ outputs = { self }: { }; }" "ACP response <one two> <three*>" ""
run_real_case broken \
	"{ outputs = { self }: { devShells.\"${system}\".default = throw \"real broken flake\"; }; }" \
	"ACP response <one two> <three*>" "real broken flake"
run_real_case null \
	"{ outputs = { self }: { devShells.\"${system}\".default = null; packages.\"${system}\".default = ${derivation}; }; }" \
	"ACP response <one two> <three*>" "default development environment is not a derivation"
run_real_case wrong-type \
	"{ outputs = { self }: { devShells.\"${system}\".default = { type = \"other\"; }; }; }" \
	"ACP response <one two> <three*>" "default development environment is not a derivation"
run_real_case impure \
	"{ outputs = { self }: { devShells.\"${system}\".default = if builtins.currentSystem == \"${system}\" then ${derivation} else null; }; }" \
	"ACP response <one two> <three*>" "currentSystem"

run_config_case() {
	name="$1"
	config_env="$2"
	case_dir="${work}/config-${name}"
	bundle="${case_dir}/bundle"
	mkdir -p "${case_dir}/bin" "${case_dir}/home/.claude/skills/stale" \
		"${bundle}/claude/skills/pair/nested" "${bundle}/claude/output-styles"
	make_agent "${case_dir}/bin"
	cat >"${case_dir}/bin/nix" <<'EOF'
#!/bin/sh
case "$1" in config) printf 'x86_64-linux\n' ;; eval) printf 'none\n' ;; esac
EOF
	chmod +x "${case_dir}/bin/nix"
	printf 'memory\n' >"${bundle}/claude/CLAUDE.md"
	printf '{"outputStyle":"grilling","env":{"A":"bundle","B":"bundle"},"permissions":{"allow":["b"]}}\n' \
		>"${bundle}/claude/settings.json"
	printf 'style\n' >"${bundle}/claude/output-styles/grilling.md"
	printf 'skill\n' >"${bundle}/claude/skills/pair/SKILL.md"
	printf 'deep\n' >"${bundle}/claude/skills/pair/nested/file"
	printf '{"runtime":"kept","env":{"A":"runtime","C":"runtime"},"permissions":{"allow":["a"]}}\n' \
		>"${case_dir}/home/.claude/settings.json"
	printf 'old\n' >"${case_dir}/home/.claude/skills/stale/SKILL.md"
	printf 'old\n' >"${case_dir}/home/.claude/skills/pair-old-file"
	# bundle は Nix store path なので、実機では書き込み不可の mode で渡される。
	chmod -R a-w "${bundle}"

	run_config_entrypoint "${case_dir}" "${config_env}"
}

run_config_entrypoint() {
	case_dir="$1"
	config_env="$2"
	(
		cd "${case_dir}"
		CHELLY_AGENT_CONFIG="${config_env}" CLAUDE_CONFIG_DIR="${case_dir}/home/.claude" \
			HOME="${case_dir}/home" PATH="${case_dir}/bin:${PATH}" \
			"${entrypoint}" agent one
	) >"${case_dir}/stdout" 2>"${case_dir}/stderr"
	expect_output "${case_dir}/stdout" "ACP response <one>"
	expect_output "${case_dir}/stderr" ""
}

run_config_case applied "${work}/config-applied/bundle"
expect_output "${work}/config-applied/home/.claude/CLAUDE.md" "memory"
expect_output "${work}/config-applied/home/.claude/output-styles/grilling.md" "style"
expect_output "${work}/config-applied/home/.claude/skills/pair/nested/file" "deep"
test -f "${work}/config-applied/home/.claude/skills/stale/SKILL.md"
jq -e '.runtime == "kept" and .outputStyle == "grilling"
  and .env == {A: "bundle", B: "bundle", C: "runtime"} and .permissions.allow == ["b"]' \
	"${work}/config-applied/home/.claude/settings.json" >/dev/null
test -z "$(find "${work}/config-applied/home" -name 'settings.json.*')"
chmod -R u+w "${work}/config-applied/bundle"
printf 'memory 2\n' >"${work}/config-applied/bundle/claude/CLAUDE.md"
printf 'style 2\n' >"${work}/config-applied/bundle/claude/output-styles/grilling.md"
chmod -R a-w "${work}/config-applied/bundle"
run_config_entrypoint "${work}/config-applied" "${work}/config-applied/bundle"
expect_output "${work}/config-applied/home/.claude/CLAUDE.md" "memory 2"
expect_output "${work}/config-applied/home/.claude/output-styles/grilling.md" "style 2"

run_config_case untouched ""
test ! -e "${work}/config-untouched/home/.claude/CLAUDE.md"
expect_output "${work}/config-untouched/home/.claude/skills/pair-old-file" "old"
jq -e '. == {runtime: "kept", env: {A: "runtime", C: "runtime"}, permissions: {allow: ["a"]}}' \
	"${work}/config-untouched/home/.claude/settings.json" >/dev/null

run_prepare_case() {
	name="$1"
	expected_stdout="$2"
	shift 2
	case_dir="${work}/prepare-${name}"
	mkdir -p "${case_dir}/bin" "${case_dir}/home" "${case_dir}/cwd"
	for path in "$@"; do
		mkdir -p "${case_dir}/cache/${path%/*}"
		case "${path}" in
		*/) ;;
		*) printf 'chelly-prepare-1:pub\n' >"${case_dir}/cache/${path}" ;;
		esac
	done
	cat >"${case_dir}/bin/agent" <<'AGENT'
#!/bin/sh
printf 'NIX_CONFIG=[%s]\nnpm_config_cache=[%s] prefer_offline=[%s]\nGOPROXY=[%s]\n' \
  "${NIX_CONFIG:-}" "${npm_config_cache:-}" "${npm_config_prefer_offline:-}" "${GOPROXY:-}"
AGENT
	printf '#!/bin/sh\n' >"${case_dir}/bin/nix"
	chmod +x "${case_dir}/bin/agent" "${case_dir}/bin/nix"
	(
		cd "${case_dir}/cwd"
		CHELLY_PREPARE_CACHE="${case_dir}/cache" HOME="${case_dir}/home" \
			PATH="${case_dir}/bin:${PATH}" "${entrypoint}" agent
	) >"${case_dir}/stdout" 2>"${case_dir}/stderr"
	expected_stdout=$(printf '%s' "${expected_stdout}" | sed "s|@CACHE@|${case_dir}/cache|g")
	expect_output "${case_dir}/stdout" "${expected_stdout}"
	expect_output "${case_dir}/stderr" ""
}

variant="${work}/variant"
mkdir -p "${variant}/bin"
extract_file /opt/chelly-claude/claude-variant "${variant}/claude-variant"
chmod +x "${variant}/claude-variant"
cat >"${variant}/bin/claude" <<'CLAUDE'
#!/bin/sh
for argument in "$@"; do
  printf '<%s>' "${argument}"
done
printf '\n'
CLAUDE
chmod +x "${variant}/bin/claude"
ln -sf "${variant}/claude-variant" "${variant}/claude-opus-medium"
PATH="${variant}/bin:${PATH}" "${variant}/claude-opus-medium" -p "one two" >"${variant}/stdout"
expect_output "${variant}/stdout" "<--model><opus><--effort><medium><-p><one two>"
if PATH="${variant}/bin:${PATH}" "${variant}/claude-variant" >/dev/null 2>&1; then
	echo "claude-variant ran without a model and effort in its name" >&2
	exit 1
fi

run_session_case() {
	name="$1"
	expected_stdout="$2"
	shift 2
	case_dir="${work}/session-${name}"
	mkdir -p "${case_dir}/bin" "${case_dir}/home"
	cat >"${case_dir}/bin/agent" <<'AGENT'
#!/bin/sh
printf 'CLAUDE_CODE_SESSION_NAME=[%s]\n' "${CLAUDE_CODE_SESSION_NAME:-}"
AGENT
	printf '#!/bin/sh\n' >"${case_dir}/bin/nix"
	chmod +x "${case_dir}/bin/agent" "${case_dir}/bin/nix"
	(
		cd "${case_dir}"
		env HOME="${case_dir}/home" PATH="${case_dir}/bin:${PATH}" "$@" "${entrypoint}" agent
	) >"${case_dir}/stdout" 2>"${case_dir}/stderr"
	expect_output "${case_dir}/stdout" "${expected_stdout}"
	expect_output "${case_dir}/stderr" ""
}

run_session_case from-chelly "CLAUDE_CODE_SESSION_NAME=[repo / fix (chelly)]" \
	"CHELLY_SESSION_NAME=repo / fix (chelly)"
run_session_case explicit "CLAUDE_CODE_SESSION_NAME=[mine]" \
	"CHELLY_SESSION_NAME=repo / fix" CLAUDE_CODE_SESSION_NAME=mine
run_session_case unset "CLAUDE_CODE_SESSION_NAME=[]"

run_prepare_case all "NIX_CONFIG=[extra-substituters = file://@CACHE@/nix?priority=10
extra-trusted-public-keys = chelly-prepare-1:pub]
npm_config_cache=[@CACHE@/npm] prefer_offline=[true]
GOPROXY=[file://@CACHE@/go/cache/download,https://proxy.golang.org,direct]" \
	nix/public-key npm/ go/cache/download/
run_prepare_case empty "NIX_CONFIG=[]
npm_config_cache=[] prefer_offline=[]
GOPROXY=[]"
