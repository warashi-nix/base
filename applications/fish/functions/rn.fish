function rn --description "Open a Rex session in the selected directory"
  set -l selected_path "$(cat "$(echo '$HOME' | psub)" "$(ghq list --full-path | psub)" | fzf --delimiter=/ --with-nth=-2,-1 --scheme=path)"
  if [ -z "$selected_path" ]
    return 1
  end
  set -l label "$(basename "$(dirname "$selected_path")")/$(basename "$selected_path")"

  if string match --quiet "$selected_path" '$HOME'
    set selected_path "$HOME"
    set label 'HOME'
  end

  # rex new は同じラベルのセッションを重複して作るので、先に探す
  set -l session_id "$(rex ls --json | jq -r --arg label "$label" 'first(.sessions[] | select(.label == $label) | .session_id) // empty')"
  if [ -z "$session_id" ]
    set session_id "$(rex new "$label" --cwd "$selected_path")"
    or return 1
  end

  rex do session.select session_id="$session_id"
end
