#!/usr/bin/env bash
# shellcheck disable=SC2016  # 専用ユーザー側の script は意図的に単一引用符で渡す
set -euo pipefail

workspaces="${CHELLY_HANDOFF_WORKSPACES:-/srv/chelly-workspaces}"

usage() {
	cat >&2 <<'EOF'
usage: chelly-handoff create [NAME [COMMIT]]
       chelly-handoff fetch [NAME]
       chelly-handoff update [NAME]
       chelly-handoff send [NAME [REF...]]
       chelly-handoff remove [NAME] [--force]
       chelly-handoff where
       chelly-handoff id NAME
       chelly-handoff name ID

create  現在の HEAD から専用領域の <ghq path>/ID に clone を作り、remote handoff-ID を追加する
        COMMIT を渡すと、HEAD を動かさずにその commit から detached HEAD と同じ形で作る
fetch   専用 clone の HEAD までの commit を remote handoff-ID に取り込み、新規追跡ファイルを検査する
update  専用 clone を本人の branch の先端に合わせ直す (未取得の commit や未コミット変更があれば止まる)
        agent が切った branch は消し、create 時の branch に戻す
        detached HEAD から create したときは、update を実行した場所の HEAD に合わせる
send    本人の REF を専用 clone の upstream/<branch> に届ける。agent の commit と作業ツリーは残す
        agent がその上に rebase すれば、fetch は届けた先端からの範囲を検査する
        REF は branch か remote-tracking branch。既定は update と同じ先端。submodule は送らない
remove  remote と bundle を消し、専用 clone を削除する (未取得の commit があれば --force が要る)
where   この repository の専用 clone を並べるディレクトリを表示する
id      NAME の ID を表示する (repository の外でも使える)
name    ID の NAME を表示する (id が作らない形の ID は失敗する)

NAME を省略すると現在の branch 名を使う。detached HEAD では NAME が要る。
ID は NAME が英数字と '.' '_' '-' だけならそのもの、それ以外は x- に UTF-8 の 16 進を続けたもの。
EOF
	exit 2
}

fail() {
	echo "chelly-handoff: $*" >&2
	exit 1
}

# stdin は bundle を渡す create 以外では /dev/null にする。端末のまま渡すと
# podman が --tty 無しで端末を attach したまま終了せず、CPU を使い続ける。
# 各スクリプトは global を読まず、agent が書き換えられる clone の設定より優先される
# GIT_CONFIG_COUNT で設定を強制する。裏の maintenance は remove の削除と競合し、
# untracked cache はコンテナのファイルシステムでは使えない。
agent() {
	local script=$1
	shift
	(
		cd "$workspaces" &&
			env -u SSH_AUTH_SOCK -u SSH_AGENT_PID \
				-u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL \
				chelly run -- bash -euc "$script" bash "$@"
	)
}

create_script='
umask 0027
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false \
  GIT_CONFIG_KEY_1=core.untrackedCache GIT_CONFIG_VALUE_1=false
parent=$1 dest=$2 base=$3 branch=$4
case "$dest" in "$parent"/?*/?*) ;; *) exit 90 ;; esac
case "$dest" in *..*) exit 90 ;; esac
# 空のディレクトリは、chelly の起動時に bind mount の元として用意されたものなので受け入れる。
if [ -L "$dest" ] || { [ -e "$dest" ] && [ -n "$(ls -A -- "$dest")" ]; }; then
  echo "workspace already exists: $dest" >&2
  exit 1
fi
mkdir -p -- "${dest%/*}"
bundle="${dest}.bundle.$$"
trap "rm -f -- \"$bundle\"" EXIT
cat >"$bundle"
mkdir -p -- "$dest"
# commit を指定した create は bundle の ref が refs/heads の外にあり、clone の既定の
# refspec では object が取り込まれないので、その ref も取り込む。
git -c init.defaultBranch="$branch" clone --quiet --no-checkout --template= \
  -c "remote.origin.fetch=+refs/chelly-handoff/*:refs/remotes/origin/chelly-handoff/*" \
  "$bundle" "$dest"
cd "$dest"
git remote remove origin
git -c core.hooksPath=/dev/null switch --quiet -c "$branch" "$base"
test "$(git rev-parse HEAD)" = "$base"
test -z "$(git -c core.fsmonitor=false status --porcelain=v1 --untracked-files=all)" ||
  { echo "new agent workspace is not clean" >&2; exit 1; }
'

# agent が branch を切っても切らなくても回収できるよう、HEAD の指す先を bundle にする。
fetch_script='
umask 0077
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false \
  GIT_CONFIG_KEY_1=core.untrackedCache GIT_CONFIG_VALUE_1=false
parent=$1 workspace=$2 base=$3
case "$workspace" in "$parent"/?*/?*) ;; *) exit 90 ;; esac
case "$workspace" in *..*) exit 90 ;; esac
cd "$workspace"
test "$(git rev-parse --verify HEAD^{commit})" != "$base" ||
  { echo "agent created no commits" >&2; exit 1; }
test -z "$(git -c core.fsmonitor=false status --porcelain=v1 --untracked-files=all)" ||
  { echo "agent workspace is not clean; commit or discard first" >&2; exit 1; }
ref=$(git symbolic-ref --quiet HEAD) || ref=HEAD
bundle="${workspace}.bundle.$$"
trap "rm -f -- \"$bundle\"" EXIT
git -c core.hooksPath=/dev/null bundle create --quiet "$bundle" "^$base" "$ref"
cat "$bundle"
'

probe_script='
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false \
  GIT_CONFIG_KEY_1=core.untrackedCache GIT_CONFIG_VALUE_1=false
parent=$1 workspace=$2
case "$workspace" in "$parent"/?*/?*) ;; *) exit 90 ;; esac
case "$workspace" in *..*) exit 90 ;; esac
test -n "$(ls -A -- "$workspace" 2>/dev/null)" || { echo missing; exit 0; }
cd "$workspace"
git rev-parse --verify HEAD^{commit}
git symbolic-ref --quiet --short HEAD || echo
git -c core.fsmonitor=false status --porcelain=v1 --untracked-files=all | wc -l
'

# 取り込みで SHA が変わるので rebase はせず、clone をそのまま本人の先端に置き換える。
# 捨ててよいことは本人側で probe の結果を見て判断済みで、ここでは clean であることだけ再確認する。
# 先端が base から動いていないと bundle は作れないので、stdin が空なら先端の存在だけ確かめる。
update_script='
umask 0027
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false \
  GIT_CONFIG_KEY_1=core.untrackedCache GIT_CONFIG_VALUE_1=false
parent=$1 workspace=$2 branch=$3 tip=$4 source=$5
case "$workspace" in "$parent"/?*/?*) ;; *) exit 90 ;; esac
case "$workspace" in *..*) exit 90 ;; esac
cd "$workspace"
test -z "$(git -c core.fsmonitor=false status --porcelain=v1 --untracked-files=all)" ||
  { echo "agent workspace is not clean; commit or discard first" >&2; exit 1; }
bundle="${workspace}.bundle.$$"
trap "rm -f -- \"$bundle\"" EXIT
cat >"$bundle"
if [ -s "$bundle" ]; then
  git bundle verify --quiet "$bundle"
  git -c core.hooksPath=/dev/null fetch --quiet --no-tags --recurse-submodules=no "$bundle" "$source"
  test "$(git rev-parse --verify FETCH_HEAD^{commit})" = "$tip"
else
  git cat-file -e "$tip^{commit}"
fi
previous=$(git symbolic-ref --quiet --short HEAD) || previous=
git -c core.hooksPath=/dev/null switch --quiet --force -C "$branch" "$tip"
if [ -n "$previous" ] && [ "$previous" != "$branch" ]; then
  git branch --quiet -D "$previous"
fi
'

# agent が作業中や rebase の途中でも受け取れるよう、HEAD・index・作業ツリーには触れず ref だけを置く。
# 送る ref が既に clone にあると bundle は作れないので、stdin が空なら object の存在だけ確かめる。
send_script='
umask 0027
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false \
  GIT_CONFIG_KEY_1=core.untrackedCache GIT_CONFIG_VALUE_1=false
parent=$1 workspace=$2
shift 2
case "$workspace" in "$parent"/?*/?*) ;; *) exit 90 ;; esac
case "$workspace" in *..*) exit 90 ;; esac
cd "$workspace"
bundle="${workspace}.bundle.$$"
trap "rm -f -- \"$bundle\"" EXIT
cat >"$bundle"
if [ -s "$bundle" ]; then
  git bundle verify --quiet "$bundle"
  git bundle unbundle "$bundle" >/dev/null
fi
git for-each-ref --format="delete %(refname)" refs/remotes/upstream/ | git update-ref --stdin
while [ $# -gt 0 ]; do
  git cat-file -e "$2^{commit}"
  git update-ref "refs/remotes/upstream/$1" "$2"
  shift 2
done
'

# submodule の URL に bundle を置くと protocol.file.allow を緩める必要があるので、
submodule_script='
umask 0027
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false \
  GIT_CONFIG_KEY_1=core.untrackedCache GIT_CONFIG_VALUE_1=false
export GIT_LITERAL_PATHSPECS=1
parent=$1 workspace=$2 path=$3 commit=$4
case "$workspace" in "$parent"/?*/?*) ;; *) exit 90 ;; esac
case "$workspace" in *..*) exit 90 ;; esac
cd "$workspace"
test "$(git ls-tree --format="%(objecttype) %(objectname)" HEAD -- "$path")" = "commit $commit" || exit 90
bundle="${workspace}.bundle.$$"
trap "rm -f -- \"$bundle\"" EXIT
cat >"$bundle"
if [ ! -e "$path/.git" ]; then
  git init --quiet --template= -- "$path"
fi
git -C "$path" -c core.hooksPath=/dev/null fetch --quiet --no-tags --recurse-submodules=no "$bundle" refs/chelly-handoff/transfer
test "$(git -C "$path" rev-parse --verify FETCH_HEAD^{commit})" = "$commit"
git -C "$path" -c core.hooksPath=/dev/null switch --quiet --detach "$commit"
git submodule --quiet absorbgitdirs -- "$path"
test -z "$(git -c core.fsmonitor=false status --porcelain=v1 --untracked-files=all -- "$path")" ||
  { echo "submodule $path is not clean after checkout" >&2; exit 1; }
'

remove_script='
parent=$1 workspace=$2
case "$workspace" in "$parent"/?*/?*) ;; *) exit 90 ;; esac
case "$workspace" in *..*) exit 90 ;; esac
rm -rf -- "$workspace"
dir=${workspace%/*}
while [ "$dir" != "$parent" ] && rmdir -- "$dir" 2>/dev/null; do
  dir=${dir%/*}
done
'

name_pattern='^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$'
id_prefix=x-
id_max_bytes=200

# ID は専用領域の path、remote 名、bundle 名になる。そのまま使えない NAME は
# 記号を path に入れないよう 16 進にし、接頭辞で元の NAME に戻せるようにする。
# 上限は path の 1 要素 (255 bytes) に bundle の一時ファイルの接尾辞が収まる長さ。
# 判定も C locale で行う。UTF-8 locale の [A-Za-z] が非 ASCII の文字に一致するかは
# libc によって違い、一致すると非 ASCII のまま path に入る。
resolve_name() {
	local LC_ALL=C hex='' i
	if [[ -n $1 ]]; then
		name=$1
	else
		name=$(git symbolic-ref --quiet --short HEAD) || fail "check out a named branch first or pass NAME"
	fi
	[[ $name != *[[:cntrl:]]* ]] || fail "NAME must not contain control characters"
	if [[ $name =~ $name_pattern && $name != "$id_prefix"* ]] &&
		git check-ref-format "refs/remotes/handoff-$name/HEAD"; then
		id=$name
		return
	fi
	for ((i = 0; i < ${#name}; i++)); do
		printf -v hex '%s%02x' "$hex" "'${name:i:1}"
	done
	id=$id_prefix$hex
	((${#id} <= id_max_bytes)) || fail "NAME '$name' is too long"
}

repo_paths() {
	toplevel=$(git rev-parse --show-toplevel) || fail "run inside the owner's repository"
	gitdir=$(git rev-parse --path-format=absolute --git-common-dir)
	remote="handoff-$id"
	bundle="$gitdir/chelly-handoff/$id.bundle"
}

# 専用 clone を変える前に、送れない submodule が無いことをここで確かめておく。
collect_submodules() {
	local entry meta path commit
	sub_paths=()
	sub_commits=()
	while IFS= read -r -d '' entry; do
		meta=${entry%%$'\t'*}
		path=${entry#*$'\t'}
		[[ $meta == "160000 commit "* ]] || continue
		commit=${meta##* }
		if [[ ! -e $toplevel/$path/.git ]]; then
			echo "chelly-handoff: submodule $path is not initialized here; not sent" >&2
			continue
		fi
		git -C "$toplevel/$path" cat-file -e "$commit^{commit}" 2>/dev/null ||
			fail "submodule $path does not have $commit; run git submodule update first"
		sub_paths+=("$path")
		sub_commits+=("$commit")
	done < <(git ls-tree -r -z "$1")
}

# bundle は ref が無いと作れないので、本人側の submodule に一時 ref を置いて送り、すぐ消す。
send_submodule() {
	local path=$1 commit=$2 repo="$toplevel/$1"
	git -C "$repo" update-ref refs/chelly-handoff/transfer "$commit"
	if ! git -C "$repo" bundle create --quiet - refs/chelly-handoff/transfer |
		agent "$submodule_script" "$workspaces" "$workspace" "$path" "$commit"; then
		git -C "$repo" update-ref -d refs/chelly-handoff/transfer
		fail "cannot send submodule $path to $workspace"
	fi
	git -C "$repo" update-ref -d refs/chelly-handoff/transfer
}

# worktree の toplevel は repo と無関係な場所になり得るので、共有の git dir から引く。
ghq_path() {
	local repo root resolved component
	local -a roots components
	repo=${gitdir%/}
	if [[ ${repo##*/} == .git ]]; then
		repo=${repo%/.git}
	fi
	repo=$(cd -P -- "$repo" && pwd -P)
	mapfile -t roots < <(git config --path --get-all ghq.root)
	((${#roots[@]})) || roots=("$HOME/ghq")
	project=
	for root in "${roots[@]}"; do
		resolved=$(cd -P -- "$root" 2>/dev/null && pwd -P) || continue
		if [[ $repo == "$resolved"/?* ]]; then
			project=${repo#"$resolved"/}
			break
		fi
	done
	[[ -n $project ]] || fail "repository $repo is not under ghq root (${roots[*]})"
	project=${project%.git}
	IFS=/ read -r -a components <<<"$project"
	for component in "${components[@]}"; do
		[[ $component =~ $name_pattern ]] || fail "ghq path '$project' is not usable under $workspaces"
	done
}

create() {
	resolve_name "$1"
	repo_paths
	! git config --get "remote.$remote.url" >/dev/null || fail "remote $remote already exists"
	ghq_path
	workspace="$workspaces/$project/$id"
	if [[ -n $2 ]]; then
		branch=
		base=$(git rev-parse --verify --quiet "$2^{commit}") || fail "commit $2 does not exist here"
		# 本人の checkout と無関係な commit なので、その gitlink に本人の submodule の中身を送らない。
		sub_paths=()
		sub_commits=()
	else
		branch=$(git symbolic-ref --quiet --short HEAD) || branch=
		base=$(git rev-parse --verify 'HEAD^{commit}')
		collect_submodules "$base"
	fi
	if [[ -n $2 ]]; then
		# bundle は ref が無いと作れないので、本人の HEAD を動かさずに一時 ref を置いて送り、すぐ消す。
		local transfer="refs/chelly-handoff/$id"
		git update-ref "$transfer" "$base"
		if ! git bundle create --quiet - "$transfer" |
			agent "$create_script" "$workspaces" "$workspace" "$base" "$id"; then
			git update-ref -d "$transfer"
			fail "cannot create $workspace"
		fi
		git update-ref -d "$transfer"
	else
		git bundle create --quiet - HEAD |
			agent "$create_script" "$workspaces" "$workspace" "$base" "${branch:-$id}"
	fi
	mkdir -p "$gitdir/chelly-handoff"
	git remote add "$remote" "$bundle"
	git config "remote.$remote.chelly-base" "$base"
	if [[ -n $branch ]]; then
		git config "remote.$remote.chelly-branch" "$branch"
	fi
	git config "remote.$remote.chelly-workspace" "$workspace"
	# 途中で失敗しても remove で片付けられるよう、submodule は remote を記録してから送る。
	for i in "${!sub_paths[@]}"; do
		send_submodule "${sub_paths[i]}" "${sub_commits[i]}"
	done
	echo "$workspace"
}

# worktree から create した場合も同じ領域を指せるよう、path は remote 設定から読む。
recorded_paths() {
	base=$(git config --get "remote.$remote.chelly-base") || fail "remote $remote was not created by chelly-handoff"
	branch=$(git config --get "remote.$remote.chelly-branch") || branch=
	agent_branch=${branch:-$id}
	workspace=$(git config --get "remote.$remote.chelly-workspace")
}

fetch() {
	resolve_name "$1"
	repo_paths
	recorded_paths
	mkdir -p "$gitdir/chelly-handoff"
	agent "$fetch_script" "$workspaces" "$workspace" "$base" </dev/null >"$bundle.tmp"
	git bundle verify --quiet "$bundle.tmp"
	mv -f -- "$bundle.tmp" "$bundle"
	head_ref=$(git bundle list-heads "$bundle" | {
		read -r _ ref
		echo "$ref"
	})
	case "$head_ref" in
	refs/heads/?*) head_name=${head_ref#refs/heads/} ;;
	HEAD) head_name=$agent_branch ;;
	*) fail "unexpected bundle head '$head_ref'" ;;
	esac
	tip="refs/remotes/$remote/$head_name"
	# agent が前回と別の branch に居たら古い名前の ref は紛らわしいだけで、
	# feat/topic の後に feat が来ると directory と衝突して fetch できないので、先に全部消す。
	git for-each-ref --format='delete %(refname)' "refs/remotes/$remote/" | git update-ref --stdin
	git fetch --quiet --no-tags "$remote" "+$head_ref:$tip"
	nearest_trusted_base "$tip"
	git config "remote.$remote.chelly-fetched-base" "$checked_base"
	echo "fetched $(git rev-parse --short "$tip") as $remote/$head_name; review with $checked_base..$remote/$head_name"
	git-check-new-ignored --object-repo "$gitdir" --policy-repo "$toplevel" "$checked_base" "$tip"
}

# 検査の起点は本人側の記録 (base と send で送った先端) からだけ選ぶ。clone の upstream の ref や
# 本人の repo に残る過去の agent の commit は agent が作れるので、起点にすると検査を素通りできる。
# rebase した agent の commit の直接の親になるのは、祖先のうち最も近いもの。
nearest_trusted_base() {
	local candidate count best_count='' sent
	mapfile -t sent < <(git config --get-all "remote.$remote.chelly-sent")
	checked_base=
	for candidate in "$base" "${sent[@]}"; do
		git merge-base --is-ancestor "$candidate" "$1" 2>/dev/null || continue
		count=$(git rev-list --count "$candidate..$1")
		if [[ -z $best_count ]] || ((count < best_count)); then
			checked_base=$candidate
			best_count=$count
		fi
	done
	[[ -n $checked_base ]] || fail "agent HEAD is on top of neither the base nor what was sent; run send and rebase onto upstream"
	((best_count > 0)) || fail "agent created no commits on top of what was sent"
}

# 送った先端は検査の起点として信頼するので、本人の branch と remote-tracking ref だけを受け付け、
# 未検査の agent の commit を指す handoff-* は拒否する。
send() {
	resolve_name "${1:-}"
	(($# == 0)) || shift
	repo_paths
	recorded_paths
	probe_agent || fail "agent workspace $workspace is missing; run create"
	local ref full short commit pairs=() bundled=() sent
	if (($# == 0)); then
		if [[ -n $branch ]]; then
			set -- "refs/heads/$branch"
		else
			set -- HEAD
		fi
	fi
	for ref in "$@"; do
		commit=$(git rev-parse --verify --quiet "$ref^{commit}") || fail "$ref does not exist here"
		full=$(git rev-parse --symbolic-full-name "$ref")
		case "$full" in
		refs/remotes/handoff-*) fail "$ref is uncollected agent work, not an owner commit" ;;
		refs/heads/?* | refs/remotes/?*/?*) short=${full#refs/heads/} short=${short#refs/remotes/} ;;
		HEAD) short=$agent_branch ;;
		*) fail "$ref is not a branch or remote-tracking branch" ;;
		esac
		pairs+=("$short" "$commit")
		git merge-base --is-ancestor "$commit" "$base" || bundled+=("$full")
	done
	if ((${#bundled[@]})); then
		git bundle create --quiet - "^$base" "${bundled[@]}" |
			agent "$send_script" "$workspaces" "$workspace" "${pairs[@]}"
	else
		agent "$send_script" "$workspaces" "$workspace" "${pairs[@]}" </dev/null
	fi
	sent=$(git config --get-all "remote.$remote.chelly-sent") || sent=
	for ((i = 0; i < ${#pairs[@]}; i += 2)); do
		[[ $'\n'$sent$'\n' == *$'\n'"${pairs[i + 1]}"$'\n'* ]] ||
			git config --add "remote.$remote.chelly-sent" "${pairs[i + 1]}"
		echo "sent $(git rev-parse --short "${pairs[i + 1]}") as upstream/${pairs[i]}"
	done
}

probe_agent() {
	probe=$(agent "$probe_script" "$workspaces" "$workspace" </dev/null) ||
		fail "cannot probe agent workspace $workspace"
	[[ $probe != missing ]] || return 1
	mapfile -t lines <<<"$probe"
	head=${lines[0]}
	head_branch=${lines[1]}
	dirty=${lines[2]}
}

require_agent_work_collected() {
	probe_agent || fail "agent workspace $workspace is missing; run create"
	git cat-file -e "$head^{commit}" 2>/dev/null ||
		fail "agent commit $head is not in this repository; run fetch first"
	[[ $dirty == 0 ]] || fail "agent workspace has uncommitted changes; commit and fetch, or discard them first"
}

# ff-only で取り込むと先端の SHA は clone と一致したまま agent の branch に居るので、
# branch も記録どおりのときだけ up to date とみなす。先端が base から動いていなければ
# bundle は作れないので、その場合は空の stdin を渡す。
update() {
	resolve_name "$1"
	repo_paths
	recorded_paths
	if [[ -n $branch ]]; then
		source="refs/heads/$branch"
		tip=$(git rev-parse --verify "$source^{commit}") || fail "branch $branch does not exist here"
	else
		source=HEAD
		tip=$(git rev-parse --verify 'HEAD^{commit}')
	fi
	require_agent_work_collected
	if [[ $head == "$tip" && $head_branch == "$agent_branch" ]]; then
		echo "$remote is up to date at $(git rev-parse --short "$tip")"
		return
	fi
	# 専用 clone の submodule は base の gitlink に揃っているので、gitlink が変わったものだけ送る。
	collect_submodules "$tip"
	local changed_paths=() changed_commits=()
	for i in "${!sub_paths[@]}"; do
		[[ $(git rev-parse --verify --quiet "$base:${sub_paths[i]}") == "${sub_commits[i]}" ]] && continue
		changed_paths+=("${sub_paths[i]}")
		changed_commits+=("${sub_commits[i]}")
	done
	if [[ $base == "$tip" ]]; then
		agent "$update_script" "$workspaces" "$workspace" "$agent_branch" "$tip" "$source" </dev/null
	else
		git bundle create --quiet - "^$base" "$source" |
			agent "$update_script" "$workspaces" "$workspace" "$agent_branch" "$tip" "$source"
	fi
	for i in "${!changed_paths[@]}"; do
		send_submodule "${changed_paths[i]}" "${changed_commits[i]}"
	done
	git config "remote.$remote.chelly-base" "$tip"
	git for-each-ref --format='delete %(refname)' "refs/remotes/$remote/" | git update-ref --stdin
	rm -f -- "$bundle" "$bundle.tmp"
	echo "updated $remote to $(git rev-parse --short "$tip"); previous base was $(git rev-parse --short "$base")"
}

remove() {
	resolve_name "$1"
	repo_paths
	force=false
	[[ ${2:-} == --force ]] && force=true
	if git config --get "remote.$remote.chelly-workspace" >/dev/null; then
		recorded_paths
		probe_agent || probe=missing
	else
		probe=missing
	fi
	if [[ $probe != missing ]] && ! $force; then
		git cat-file -e "$head^{commit}" 2>/dev/null ||
			fail "agent commit $head is not in this repository; run fetch first or pass --force"
		[[ $dirty == 0 ]] || fail "agent workspace has uncommitted changes; pass --force to discard them"
	fi
	[[ $probe == missing ]] || agent "$remove_script" "$workspaces" "$workspace" </dev/null
	if git config --get "remote.$remote.url" >/dev/null; then
		git remote remove "$remote"
	fi
	rm -f -- "$bundle" "$bundle.tmp"
	echo "removed $remote"
}

# 本人側の Emacs などが clone を列挙するときに、ghq の path の導出をここだけに置く。
where() {
	gitdir=$(git rev-parse --path-format=absolute --git-common-dir) || fail "run inside the owner's repository"
	ghq_path
	echo "$workspaces/$project"
}

[[ $# -ge 1 ]] || usage
case "$1" in
create)
	[[ $# -le 2 || ($# -eq 3 && -n $2 && -n $3) ]] || usage
	create "${2:-}" "${3:-}"
	;;
fetch)
	[[ $# -le 2 ]] || usage
	fetch "${2:-}"
	;;
update)
	[[ $# -le 2 ]] || usage
	update "${2:-}"
	;;
send)
	shift
	send "$@"
	;;
remove)
	if [[ ${2:-} == --force ]]; then
		[[ $# -eq 2 ]] || usage
		remove "" --force
	else
		[[ $# -le 3 ]] || usage
		remove "${2:-}" "${3:-}"
	fi
	;;
where)
	[[ $# -eq 1 ]] || usage
	where
	;;
id)
	[[ $# -eq 2 && -n $2 ]] || usage
	resolve_name "$2"
	echo "$id"
	;;
name)
	[[ $# -eq 2 && -n $2 ]] || usage
	given=$2
	candidate=$given
	if [[ $given =~ ^$id_prefix([0-9a-f][0-9a-f])+$ ]]; then
		hex=${given#"$id_prefix"}
		escaped=
		for ((i = 0; i < ${#hex}; i += 2)); do
			escaped+="\\x${hex:i:2}"
		done
		printf -v candidate '%b' "$escaped"
	fi
	# ID に戻して一致したものだけを名前とみなす。id が作らない形の ID は、どの名前の clone でもない。
	# resolve_name は名前が不正なら exit するので subshell で呼ぶ。
	if [[ -z $candidate ]] || ! (resolve_name "$candidate" >/dev/null 2>&1 && [[ $id == "$given" ]]); then
		fail "'$given' is not a handoff id"
	fi
	printf '%s\n' "$candidate"
	;;
*) usage ;;
esac
