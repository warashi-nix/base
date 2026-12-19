# 使い方: chelly-vm-reclaim images|volumes|all
mode=${1:-}

# 準備の store は準備の cache の署名鍵を持ち、片方だけ消すと残った cache を検証できなくなる。
# 使われている volume が 1 つでもあれば、どれも消さない。
reclaim_volumes() {
	local volume existing=()
	for volume in "${volumes[@]}"; do
		podman volume exists "$volume" || continue
		if [[ -n $(podman ps --all --quiet --filter "volume=$volume") ]]; then
			echo "chelly-vm-reclaim: $volume is in use; keeping the volumes" >&2
			return 75
		fi
		existing+=("$volume")
	done
	if ((${#existing[@]})); then
		podman volume rm "${existing[@]}"
	fi
}

case $mode in
images | volumes | all) ;;
*)
	echo "usage: chelly-vm-reclaim images|volumes|all" >&2
	exit 64
	;;
esac

# 溢れたときに何が増えたかを後から追えるよう、前後の内訳を出す。満杯で出せなくても回収は進める。
podman system df --verbose || true
status=0
case $mode in
images) podman image prune --force ;;
volumes) reclaim_volumes || status=$? ;;
all)
	# 使われていない image も消す。chelly:latest は次の chelly build が作り直す。
	podman image prune --all --force
	reclaim_volumes || status=$?
	;;
esac
podman system df || true
exit "$status"
