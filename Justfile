_default:
  @just --list

emacs-lock:
  nix run .#lock --impure && nix flake update my-emacs-pkgs

emacs-update:
  cd ./applications/emacs/twist/lock && nix flake update && cd - && nix flake update my-emacs-pkgs

# nix build を挟まないのは、1 ファイル直すたびの往復を短く保つため。
# <pkg>-contract-test.el を拾わないのは、上流を実物として require するため素の Emacs では成立しないから。
test-emacs PACKAGE='':
  #!/usr/bin/env bash
  set -euo pipefail
  cd "{{ justfile_directory() }}/applications/emacs/twist/packages"
  status=0
  for dir in {{ if PACKAGE == "" { "*" } else { PACKAGE } }}; do
    [ -f "$dir/$dir-test.el" ] || continue
    echo "==> $dir"
    ( cd "$dir" && "${EMACS:-emacs}" -Q --batch -L . -l "$dir-test.el" -f ert-run-tests-batch-and-exit ) || status=1
  done
  exit $status

