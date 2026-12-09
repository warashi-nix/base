;;; warashi-agentel.el --- agentel の起動まわり  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Shinnosuke Sawada-Dazai

;; Version: 0.1.0
;; Package-Requires: ((emacs "31.1") (agentel "0.1.0") (warashi-chelly-workspace "0.1.0"))
;; Keywords: convenience, tools

;;; Code:

(require 'project)
(require 'subr-x)
(require 'warashi-chelly-workspace)
(declare-function agentel-start "agentel")
(declare-function agentel-session-buffer "agentel-session")

(defconst warashi-agentel-dedicated-command-prefix '("chelly" "run" "--")
  "専用作業領域の中で agent の前に置くコマンド列。")

(defun warashi-agentel--dedicated-directory (directory)
  "専用作業領域の中の DIRECTORY の実体のパスを返す。外なら `user-error'。"
  (when (file-remote-p directory)
    (user-error "agents run only inside %s: %s"
                warashi-chelly-workspace-root directory))
  (let* ((lexical (file-name-as-directory (expand-file-name directory)))
         (lexical-root (file-name-as-directory
                        (expand-file-name warashi-chelly-workspace-root)))
         (canonical (file-name-as-directory (file-truename lexical)))
         (canonical-root (file-name-as-directory
                          (file-truename lexical-root))))
    (cond
     ((or (equal canonical canonical-root)
          (file-in-directory-p canonical canonical-root))
      canonical)
     ((string-prefix-p lexical-root lexical)
      (user-error "chelly path escapes dedicated workspace: %s"
                  lexical))
     (t
      (user-error "agents run only inside %s: %s"
                  warashi-chelly-workspace-root lexical)))))

(defun warashi-agentel--session-name-command (options)
  "OPTIONS の :project か :cwd の project 名で session 名を付けるコマンド列を返す。"
  ;; `agentel-environment' で渡さないのは、変数が prefix の先頭の chelly に
  ;; しか届かず、NixOS では sudo と runner が環境を捨てるため。通すには
  ;; 権限境界の許可を広げることになる。
  (when-let* ((name (or (plist-get options :project)
                        (when-let* ((project (project-current nil (plist-get options :cwd))))
                          (project-name project)))))
    (list "env" (concat "CLAUDE_CODE_SESSION_NAME=" name))))

(defun warashi-agentel-command-prefix (options)
  "起動 option の OPTIONS で agent を動かすコマンド列を返す。
`agentel-command-prefix' 用。"
  ;; 起動コマンドを通らない /resume でも拒否するため、ここでも判定する。
  (warashi-agentel--dedicated-directory (plist-get options :cwd))
  ;; chelly の入口が --profile と --handoff をこの順で run の前に受け取る。
  (append (list (car warashi-agentel-dedicated-command-prefix))
          (when-let* ((profile (plist-get options :profile)))
            (list "--profile" profile))
          (when-let* ((handoff (plist-get options :handoff)))
            (list "--handoff" handoff))
          (cdr warashi-agentel-dedicated-command-prefix)
          (warashi-agentel--session-name-command options)))

(defvar warashi-agentel-variants nil
  "起動コマンドの一覧。要素は (NAME . COMMAND) で、定義順に並ぶ。")

(defun warashi-agentel-register-variant (name command)
  "NAME で選べる起動コマンド COMMAND を一覧に載せる。"
  ;; 同じ NAME を上書きするのは、設定を評価し直すたびに候補が伸びるのを
  ;; 防ぐため。
  (if-let* ((found (assoc name warashi-agentel-variants)))
      (setcdr found command)
    (setq warashi-agentel-variants
          (append warashi-agentel-variants (list (cons name command))))))

(defun warashi-agentel--start (agent model effort &rest options)
  "AGENT の session を MODEL と EFFORT で表示せずに起動する。
OPTIONS は `agentel-start' に足す option。"
  ;; agentel は agent をローカルで動かし、cwd もそのまま渡すので、TRAMP 先の
  ;; path では agent が作業場所を見失う。
  (when (file-remote-p default-directory)
    (user-error "agentel cannot start an agent over TRAMP: %s"
                default-directory))
  (require 'agentel)
  ;; 専用領域の判定を起動前に済ませるのは、`agentel-command-prefix' で拒否
  ;; すると作りかけの session buffer が残るため。実体のパスを渡すのは、専用
  ;; runner が作業領域を実体のパスで mount するため。
  (apply #'agentel-start
         :cwd (warashi-agentel--dedicated-directory default-directory)
         :agent agent
         :display nil
         :model model
         :effort effort
         options))

(defun warashi-agentel--variant-forms (agent variants)
  "AGENT の VARIANTS から起動コマンドを定義する form の列を返す。
VARIANTS の各要素は (NAME MODEL EFFORT)。"
  (mapcan
   (pcase-lambda (`(,name ,model ,effort))
     (let* ((label (format "%s-%s" agent name))
            (fn (intern (format "warashi-agentel-%s" label)))
            (eshell-fn (intern (format "eshell/%s" label))))
       (list
        `(defun ,fn (&rest options)
           ,(format "%s を model %s / effort %s で起動する。
OPTIONS は `agentel-start' に足す option。" agent model effort)
           (interactive)
           (apply #'warashi-agentel--start ',agent ,model ,effort options))
        `(defun ,eshell-fn (&rest _args)
           ,(format "eshell から `%s' を起動し、起動した buffer を示す。" fn)
           ;; session をそのまま返すと、eshell が struct を丸ごと出力する。
           (format ,(format "%s: started %%s" label)
                   (buffer-name (agentel-session-buffer (,fn)))))
        `(warashi-agentel-register-variant ,label ',fn))))
   variants))

(defmacro warashi-agentel-define-claude-variants (&rest variants)
  "VARIANTS から Claude の起動コマンドを定義する。
VARIANTS の各要素は (NAME MODEL EFFORT)。NAME ごとに
`warashi-agentel-claude-NAME' と `eshell/claude-NAME' を作る。"
  `(progn ,@(warashi-agentel--variant-forms 'claude variants)))

(defun warashi-agentel-read-variant ()
  "起動する variant のコマンドを選ばせて返す。"
  (let ((name (completing-read "Agent: "
                               (mapcar #'car warashi-agentel-variants)
                               nil t)))
    (alist-get name warashi-agentel-variants nil nil #'equal)))

(defconst warashi-agentel-web-profile "web"
  "WebFetch と WebSearch を agent に許す chelly の profile。")

(defun warashi-agentel--profile-options (profile)
  "PROFILE で起動させる起動 option を返す。PROFILE が nil なら空。"
  (when profile (list :profile profile)))

(defun warashi-agentel-project-switch (&optional profile)
  "variant を選んで PROFILE で起動し、`project-switch-project' のメニューに戻る。"
  (interactive (list (when current-prefix-arg warashi-agentel-web-profile)))
  (when-let* ((command (warashi-agentel-read-variant)))
    ;; `project-switch-project' は選んだ project を override に入れるだけで、
    ;; `default-directory' は呼び出し元の buffer のまま残す。
    (let ((default-directory (or project-current-directory-override
                                 default-directory)))
      (apply command (warashi-agentel--profile-options profile))))
  ;; メニューを開き直すのは、`project-current-directory-override' が
  ;; ディスパッチしたコマンドの終了で消えるため。起動して戻るだけでは元の
  ;; project に居る状態になり、続けて magit を開くのに project を選び直す
  ;; ことになる。M-x から呼んだときに開かないのは、戻る先のメニューが無いため。
  (when project-current-directory-override
    (project-switch-project project-current-directory-override)))

(defun warashi-agentel-project-switch-web ()
  "`warashi-agentel-project-switch' を web profile で行う。"
  ;; project のディスパッチは prefix 引数を渡せないので、別のコマンドにする。
  (interactive)
  (warashi-agentel-project-switch warashi-agentel-web-profile))

(defcustom warashi-agentel-handoff-directory nil
  "横断作業の session を起動するディレクトリ。"
  :type '(choice (const nil) directory)
  :group 'warashi-chelly-workspace)

(defun warashi-agentel-handoff-candidates ()
  "集められる handoff 名を (NAME . 参加 repo の一覧) で返す。"
  ;; 集める clone の判定を Emacs に複製しないため、chelly が shell に返す補完を読む。
  ;; stderr には cobra の終わりの報告が出るので混ぜない。TRAMP の buffer から呼んでも
  ;; ローカルの chelly に聞くよう、cwd はローカルにあるディレクトリにする。
  (with-temp-buffer
    (let ((default-directory temporary-file-directory))
      (call-process (car warashi-agentel-dedicated-command-prefix) nil '(t nil) nil
                    "__complete" "--handoff" ""))
    (delq nil
          (mapcar (lambda (line)
                    (pcase (split-string line "\t")
                      (`(,name ,repositories) (cons name repositories))))
                  (split-string (buffer-string) "\n" t)))))

(defun warashi-agentel--read-handoff ()
  "集められる handoff 名から一つ選ばせる。候補が無ければ `user-error'。"
  (let ((candidates (or (warashi-agentel-handoff-candidates)
                        (user-error "No handoff clone to collect; create one first"))))
    (completing-read
     "Handoff: "
     (lambda (string predicate action)
       (if (eq action 'metadata)
           `(metadata (annotation-function
                       . ,(lambda (name)
                            (when-let* ((repositories (cdr (assoc name candidates))))
                              (concat "  " repositories)))))
         (complete-with-action action candidates string predicate)))
     nil t)))

(defun warashi-agentel-handoff (name command &optional profile)
  "handoff NAME の clone を集め、起動コマンド COMMAND を PROFILE で動かす。
`warashi-agentel-handoff-directory' で起動する。"
  (interactive (list (warashi-agentel--read-handoff)
                     (warashi-agentel-read-variant)
                     (when current-prefix-arg warashi-agentel-web-profile)))
  (when (string-empty-p name)
    (user-error "handoff name is required"))
  (unless warashi-agentel-handoff-directory
    (user-error "warashi-agentel-handoff-directory is not set"))
  (let ((default-directory (file-name-as-directory warashi-agentel-handoff-directory)))
    (apply command :handoff name :project (format "%s (handoff)" name)
           (warashi-agentel--profile-options profile))))

(provide 'warashi-agentel)
;;; warashi-agentel.el ends here
