#!/usr/bin/env bash
bind C-g send-prefix

set -g renumber-windows on

set -g status-position bottom

set -g status-left " #S "
set -g status-left-length 0
set -g status-right " #h | %Y-%m-%d(%a) %H:%M "
set -g status-right-length 0
set -g status-justify absolute-centre

set -g set-titles on
set -g set-titles-string '#T'

set -as terminal-features ',xterm-ghostty:256:clipboard:ccolour:cstyle:extkeys:focus:hyperlinks:margins:mouse:osc7:overline:progressbar:RGB:strikethrough:sync:title:usstyle'

bind C-c new-window

# shell の起動を待たずに済むよう、window ではなく popup を使う
bind N display-popup -E -w 80% -h 80% -T ' tn ' 'exec fish -c tn'
bind W display-popup -E -w 80% -h 80% -d "#{pane_current_path}" -T ' tw ' 'exec fish -c tw'
bind A display-popup -E -w 80% -h 80% -T ' ta ' 'exec fish -c ta'

bind C-t move-window -t 0

bind v split-window -h -c "#{pane_current_path}"
bind s split-window -v -c "#{pane_current_path}"

bind C-v select-layout main-vertical-mirrored
bind C-s select-layout main-horizontal
set -g main-pane-height "50%"
set -g main-pane-width "50%"

bind -r C-o rotate-window -D
bind -r M-o rotate-window -U

bind -r C-h select-pane -L
bind -r C-j select-pane -D
bind -r C-k select-pane -U
bind -r C-l select-pane -R

set -g bell-action any
set -wg monitor-bell on
set -g visual-bell both

set -s set-clipboard on

set -s extended-keys on

set -g allow-passthrough on
set -g allow-rename on
set -g allow-set-title on
set -g alternate-screen on

set -wg aggressive-resize on
set -wg automatic-rename on

set -wg popup-border-lines rounded
set -wg pane-scrollbars off

set -ga update-environment TERM
set -ga update-environment TERM_PROGRAM

bind C-q run-shell \
	'exec tmux split-window -v -l 5 \
		-c "#{pane_current_path}" \
		"exec vim promptpane://tmux/#{pane_id}"'
