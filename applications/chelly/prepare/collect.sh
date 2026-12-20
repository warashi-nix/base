#!/usr/bin/env bash
# .git は agent が書けるので、git の設定から動くもの (fsmonitor・hook) はこのコンテナの中に閉じる。
set -euo pipefail
pattern='(^|/)(flake\.lock|[^/]*\.nix|package(-lock)?\.json|pnpm-lock\.yaml|yarn\.lock|\.npmrc|go\.(mod|sum|work|work\.sum)|Cargo\.(toml|lock))$'
# chelly handoff の clone は submodule を init せずに check out するので、active でなくても中を列挙する。
git -c safe.directory='*' -c core.fsmonitor=false -c submodule.active=. ls-files -z --cached --recurse-submodules |
	while IFS= read -r -d '' file; do
		if [[ $file =~ $pattern && -f $file && ! -L $file ]]; then
			printf '%s\0' "$file"
		fi
	done |
	tar --null --no-recursion --files-from=- --create --file=-
