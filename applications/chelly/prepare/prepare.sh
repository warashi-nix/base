#!/usr/bin/env bash
# 準備は取得だけで、build するのは cache に無い fixed-output derivation (vendorHash など) に限る。
# FOD は網が要るので agent では作れず、出力は hash で固定されている。他の repo 由来の builder は
# 網のあるこのコンテナで動かさない。
set -euo pipefail
hash=$1
cache=$CHELLY_PREPARE_CACHE
# 入れ子の podman で使う image (空白区切り)。ホストの設定から来るので集合の hash に入らず、stamp に含める。
images=${CHELLY_PREPARE_IMAGES:-}
stamp=$cache/prepared/$(printf '%s\n%s' "$hash" "$images" | sha256sum | cut -c1-64)

# 済んだ集合は、別の集合の準備が lock を持っていても待たない。stamp は準備の最後に置くので、
# lock の外から見ても書きかけの cache を指さない。
[[ -e $stamp ]] && exit 0

# 同じ volume を使う準備が同時に走っても、store と cache に並行に書かない。
exec 9>"$cache/.lock"
if ! flock -n 9; then
	echo "chelly-prepare: waiting for another preparation to finish" >&2
	flock 9
fi
[[ -e $stamp ]] && exit 0

if ! command -v nix >/dev/null 2>&1; then
	/opt/nix-installer/install --no-daemon --no-channel-add --no-modify-profile
fi

src=$(mktemp -d)
tar --extract --file=- --directory="$src" --no-same-owner --no-same-permissions

if [[ -f $src/flake.nix ]]; then
	secret=/nix/var/chelly-prepare/secret
	mkdir -p "$cache/nix" "${secret%/*}"
	if [[ ! -s $secret ]]; then
		nix key generate-secret --key-name chelly-prepare-1 >"$secret.tmp"
		mv "$secret.tmp" "$secret"
	fi
	nix key convert-secret-to-public <"$secret" >"$cache/nix/public-key.tmp"
	mv "$cache/nix/public-key.tmp" "$cache/nix/public-key"

	# IFD も含めて、repo 由来の derivation をこのコンテナで build しない。
	nixf=(--accept-flake-config --max-jobs 0)
	system=$(nix config show system)
	# entrypoint と同じ順で、agent が入る開発環境を選ぶ。
	attr=$(nix eval "${nixf[@]}" --raw "path:$src#." --apply "
	  flake:
	  let s = \"$system\"; in
	  if flake ? devShells && flake.devShells ? \${s} && flake.devShells.\${s} ? default then \"devShells.\${s}.default\"
	  else if flake ? devShell && flake.devShell ? \${s} then \"devShell.\${s}\"
	  else if flake ? packages && flake.packages ? \${s} && flake.packages.\${s} ? default then \"packages.\${s}.default\"
	  else if flake ? defaultPackage && flake.defaultPackage ? \${s} then \"defaultPackage.\${s}\"
	  else \"\"")
	nix flake archive "${nixf[@]}" "path:$src"
	if [[ -n $attr ]]; then
		# --max-jobs 0 は substituter から取れない derivation で失敗するが、取れる build 入力は
		# --keep-going で取り切る。agent はそれを使って残りを自分で build する。
		nix build "${nixf[@]}" --no-link --keep-going "path:$src#$attr" || true
		# nix develop は devShell の閉包とは別に、flake の nixpkgs の bashInteractive を使う。
		nix build "${nixf[@]}" --no-link --inputs-from "path:$src" nixpkgs#bashInteractive || true
		mapfile -t fods < <(
			nix build "${nixf[@]}" --no-link --dry-run "path:$src#$attr" 2>&1 |
				sed -n '/will be built:$/,/^[^ ]/s|^  \(/nix/store/[^ ]*\.drv\)$|\1|p' |
				while IFS= read -r drv; do
					nix derivation show "$drv" |
						jq -e 'if has("derivations") then .derivations else . end | .[].outputs | any(has("hash"))' >/dev/null &&
						printf '%s\n' "$drv"
				done
		)
		if ((${#fods[@]})); then
			nix build --accept-flake-config --no-link --keep-going "${fods[@]/%/^*}"
		fi
		# 網の一時的な失敗で取り残した path があれば stamp を置かず、次の起動で取り直す。
		# grep -q が先に閉じると pipefail で nix 側が失敗に見えるので、出力を取り切ってから見る。
		remaining=$(nix build "${nixf[@]}" --no-link --dry-run "path:$src#$attr" 2>&1 || true)
		if [[ $remaining == *'will be fetched'* ]]; then
			echo "chelly-prepare: some dependencies could not be fetched" >&2
			exit 1
		fi
	fi
	nix copy --all --to "file://$cache/nix?secret-key=$secret&compression=zstd"
fi

# npm は lockfile のとおりに cache だけを埋め、lifecycle script は走らせない。node_modules は捨てる。
# agent は read-only の cache から offline で入れる。cache は integrity でも引けるので、中継の URL で
# 取ったものを agent は lockfile の元の URL のまま使える。
npm_args=(--ignore-scripts --cache "$cache/npm" --no-audit --no-fund)
if [[ -n ${CHELLY_PREPARE_NPM_RELAY:-} ]]; then
	# private な registry は token を持つ中継に平文で話す。lockfile の resolved の host を中継に書き換える。
	# 中継は同じ network にいるので、HTTP_PROXY があっても proxy を通さずに話す。
	relay_host=${CHELLY_PREPARE_NPM_RELAY#*://}
	npm_args+=(--registry="$CHELLY_PREPARE_NPM_RELAY" --replace-registry-host="$CHELLY_PREPARE_NPM_HOST"
		--noproxy="${relay_host%%[:/]*}")
fi
while IFS= read -r -d '' lock; do
	work=$(mktemp -d)
	cp -R "${lock%/*}/." "$work"
	(cd "$work" && npm ci "${npm_args[@]}" >&2)
	rm -rf "$work"
done < <(find "$src" -name package-lock.json -not -path '*/node_modules/*' -print0)

# go は image に無いので、repo が lock した nixpkgs から取る。agent は自分の GOMODCACHE を持ち、
# この cache を GOPROXY の file:// として先に引く。
mapfile -d '' gomods < <(find "$src" -name go.mod -print0)
if ((${#gomods[@]})); then
	inputs=()
	[[ -f $src/flake.lock ]] && inputs=(--inputs-from "path:$src")
	go=$(nix build --accept-flake-config --no-link --print-out-paths "${inputs[@]}" "nixpkgs#go^out")/bin/go
	for gomod in "${gomods[@]}"; do
		(cd "${gomod%/*}" && GOMODCACHE=$cache/go GOFLAGS=-modcacherw "$go" mod download >&2)
	done
fi

# image は skopeo で tar に取り、準備に入れ子の podman の権限を渡さない。agent は要るときに podman load する。
# tag は書き換わりうるが、取り直すのは tar を消したときだけにする。
if [[ -n $images ]]; then
	mkdir -p "$cache/images"
	skopeo=$(nix build --no-link --print-out-paths "nixpkgs#skopeo^out")/bin/skopeo
	read -r -a refs <<<"$images"
	for ref in "${refs[@]}"; do
		file=$cache/images/$(printf '%s' "$ref" | tr -c 'A-Za-z0-9._-' '_').tar
		[[ -s $file ]] && continue
		rm -f "$file.tmp"
		"$skopeo" copy --quiet "docker://$ref" "docker-archive:$file.tmp:$ref" >&2
		mv "$file.tmp" "$file"
	done
fi

mkdir -p "$cache/prepared"
touch "$stamp"
