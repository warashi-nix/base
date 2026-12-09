#!/usr/bin/env bash
set -euo pipefail

usage() {
	echo "usage: chelly [--profile NAME] [--handoff NAME] run [-- command [args...]]" >&2
	exit 2
}

fail() {
	echo "chelly: $*" >&2
	exit 1
}

base_mounts=$CHELLY_PROFILE_MOUNTS
specs=$CHELLY_PROFILE_SPECS
next=$CHELLY_PROFILE_NEXT
unset CHELLY_PROFILE_MOUNTS CHELLY_PROFILE_SPECS CHELLY_PROFILE_NEXT CHELLY_AGENT_PROFILE

profiles=()
declare -A profile_mounts=()
while IFS= read -r spec; do
	[[ -n $spec ]] || continue
	profiles+=("${spec%%=*}")
	profile_mounts[${spec%%=*}]=${spec#*=}
done <<<"$specs"

# cobra の補完 (__complete ARGS... 入力中の語) のうち、本体が知らない --profile の部分を受ける。
if [[ ${1:-} == __complete || ${1:-} == __completeNoDesc ]] && [[ ${2:-} == --profile ]]; then
	if [[ $# -eq 3 ]]; then
		for profile in "${profiles[@]}"; do
			[[ $profile == "$3"* ]] && echo "$profile"
		done
		echo :4
		exit 0
	fi
	exec "$next" "$1" "${@:4}"
fi

[[ ${1:-} == --profile ]] || exec "$next" "$@"
[[ $# -ge 3 ]] || usage
# 設定を重ねる mount は run にしか効かないので、他の subcommand では profile を受けない。
[[ $3 == run || $3 == --handoff ]] || usage
[[ -v profile_mounts[$2] ]] || fail "unknown profile '$2'"
mounts=${profile_mounts[$2]}
export CHELLY_AGENT_PROFILE=$2
shift 2
[[ -z $mounts ]] || export CHELLY_ADDITIONAL_MOUNTS="${CHELLY_ADDITIONAL_MOUNTS:-$base_mounts},$mounts"
exec "$next" "$@"
