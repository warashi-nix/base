;;; warashi-chelly-handoff.el --- Magit から chelly-handoff を呼ぶ  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Shinnosuke Sawada-Dazai

;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1") (magit "4.0") (transient "0.5") (warashi-chelly-workspace "0.1.0") (warashi-git-wit "0.1.0"))
;; Keywords: convenience, vc

;;; Code:

(require 'magit)
(require 'transient)
(require 'warashi-chelly-workspace)
(require 'warashi-git-wit)

(defun warashi-chelly-handoff--parse-names (lines)
  "`git config --get-regexp' の LINES から handoff を (NAME . ID) で返す。"
  (delq nil
        (mapcar (lambda (line)
                  (when (string-match "\\`remote\\.handoff-\\(.+\\)\\.chelly-base " line)
                    (let ((id (match-string 1 line)))
                      (cons (warashi-chelly-workspace-name id) id))))
                lines)))

(defun warashi-chelly-handoff--names ()
  "現在の repository の handoff を (NAME . ID) で返す。"
  (warashi-chelly-handoff--parse-names
   (magit-git-lines "config" "--get-regexp" "^remote\\.handoff-.*\\.chelly-base$")))

(defun warashi-chelly-handoff--id (name)
  "現在の repository の handoff NAME の ID を返す。見つからなければ NAME。"
  (or (cdr (assoc name (warashi-chelly-handoff--names))) name))

(defun warashi-chelly-handoff--read-name (verb)
  "VERB の対象にする handoff 名を読む。一つしか無ければ聞かない。"
  (pcase (mapcar #'car (warashi-chelly-handoff--names))
    ('nil (user-error "No chelly-handoff workspace in this repository"))
    (`(,name) name)
    (names (completing-read (format "%s handoff: " verb) names nil t))))

(defun warashi-chelly-handoff--start (args &optional after)
  "repository の toplevel で chelly-handoff を ARGS で起動する。
AFTER があれば、終わった後に終了コードを渡して呼ぶ。"
  (when (file-remote-p default-directory)
    (user-error "chelly-handoff must run on the local host, not over TRAMP"))
  (unless (warashi-chelly-workspace-available-p)
    (user-error "%s is not installed on this host"
                warashi-chelly-workspace-handoff-program))
  (let* ((default-directory (or (magit-toplevel)
                                (user-error "Not inside a Git repository")))
         ;; pty だと chelly の stdout が端末になり、podman が --tty で
         ;; 端末を attach しようとする。パスフレーズなどの入力も要らない。
         (magit-process-connection-type nil)
         (process (apply #'magit-start-process
                         warashi-chelly-workspace-handoff-program nil args)))
    (when (and process after)
      (set-process-sentinel
       process
       (lambda (process event)
         (magit-process-sentinel process event)
         (when (memq (process-status process) '(exit signal))
           (let ((default-directory (process-get process 'default-dir)))
             (funcall after (process-exit-status process)))))))
    process))

(defun warashi-chelly-handoff--log-range (base refs)
  "BASE から REFS の唯一の ref までの範囲を返す。一つでなければ nil。"
  (when (and base refs (null (cdr refs)))
    (format "%s..%s" base (car refs))))

(defun warashi-chelly-handoff--after-fetch (id status)
  "handoff ID の fetch が STATUS で終わった後に、受け取った範囲の log を開く。"
  ;; 1 は新規追跡ファイルの検査で見つかった場合で、ref は受け取り済み。
  ;; 何が引っかかったかは process buffer にしか出ないので、log と並べて見せる。
  (when (memq status '(0 1))
    (let* ((remote (concat "handoff-" id))
           (range (warashi-chelly-handoff--log-range
                   (magit-get "remote" remote "chelly-fetched-base")
                   (magit-git-lines "for-each-ref" "--format=%(refname:short)"
                                    (format "refs/remotes/%s/" remote)))))
      (when range
        (apply #'magit-log-setup-buffer (list range) (magit-log-arguments)))
      (when (eq status 1)
        (magit-process-buffer)))))

(defun warashi-chelly-handoff-fetch (name)
  "専用 clone の handoff NAME の commit を受け取り、その範囲の log を開く。"
  (interactive (list (warashi-chelly-handoff--read-name "Fetch")))
  (let ((id (warashi-chelly-handoff--id name)))
    (warashi-chelly-handoff--start
     (list "fetch" name)
     (lambda (status) (warashi-chelly-handoff--after-fetch id status)))))

(defun warashi-chelly-handoff-update (name)
  "専用 clone の handoff NAME を記録した branch の先端に合わせ直す。"
  (interactive (list (warashi-chelly-handoff--read-name "Update")))
  (warashi-chelly-handoff--start (list "update" name)))

(defun warashi-chelly-handoff-send (name refs)
  "REFS を handoff NAME の専用 clone に送る。REFS が空なら記録した branch を送る。"
  (interactive
   (list (warashi-chelly-handoff--read-name "Send to")
         (magit-completing-read-multiple
          "Send refs (empty for the recorded branch): "
          (magit-list-refnames '("refs/heads" "refs/remotes")))))
  (warashi-chelly-handoff--start (append (list "send" name) refs)))

(defun warashi-chelly-handoff-create (name)
  "現在の HEAD から handoff NAME の専用 clone を作る。"
  (interactive
   ;; git-wit の worktree は detached なので branch 名が無く、作業の名前は memo にある。
   (let ((default (or (when-let* ((toplevel (magit-toplevel)))
                        (warashi-git-wit-memo toplevel))
                      (magit-get-current-branch))))
     (list (read-string (format-prompt "Create handoff" default) nil nil default))))
  ;; chelly-handoff は空の NAME を省略とみなし、branch 名で作ってしまう。
  (when (string-empty-p name)
    (user-error "Handoff name must not be empty"))
  (warashi-chelly-handoff--start (list "create" name)))

(defun warashi-chelly-handoff-remove (name args)
  "handoff NAME の専用 clone と remote を消す。
ARGS に --force があれば、受け取っていない変更も捨てる。"
  (interactive (list (warashi-chelly-handoff--read-name "Remove")
                     (transient-args 'warashi-chelly-handoff)))
  (let ((force (member "--force" args)))
    (unless (y-or-n-p (format "Remove handoff %s%s? " name
                              (if force " and discard uncollected work" "")))
      (user-error "Aborted"))
    (warashi-chelly-handoff--start (append (list "remove" name) (and force '("--force"))))))

;;;###autoload (autoload 'warashi-chelly-handoff "warashi-chelly-handoff" nil t)
(transient-define-prefix warashi-chelly-handoff ()
  "専用 clone との受け渡し。"
  ["Arguments"
   ("-f" "Discard uncollected work on remove" "--force")]
  ["chelly-handoff"
   ("c" "Create" warashi-chelly-handoff-create)
   ("f" "Fetch" warashi-chelly-handoff-fetch)
   ("u" "Update" warashi-chelly-handoff-update)
   ("s" "Send refs" warashi-chelly-handoff-send)
   ("k" "Remove" warashi-chelly-handoff-remove)])

;;;###autoload
(defun warashi-chelly-handoff-install ()
  "`magit-dispatch' と Magit の buffer の \"@\" から handoff を開けるようにする。"
  (keymap-set magit-mode-map "@" #'warashi-chelly-handoff)
  (transient-append-suffix 'magit-dispatch "!"
    '("@" "Chelly handoff" warashi-chelly-handoff)))

(provide 'warashi-chelly-handoff)
;;; warashi-chelly-handoff.el ends here
