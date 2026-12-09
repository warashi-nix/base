;;; warashi-agentel-test.el --- agentel の起動まわりのテスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
;; 起動コマンドが中で読み込むと、差し替えた `agentel-start' が戻されるため。
(require 'agentel)
(require 'warashi-agentel)

(defmacro warashi-agentel-test--capture-start (&rest body)
  "BODY を実行し、`agentel-start' に渡った引数の plist を返す。"
  (declare (indent 0))
  `(let ((captured nil))
     (cl-letf (((symbol-function 'agentel-start)
                (lambda (&rest args) (setq captured args))))
       ,@body)
     captured))

(defmacro warashi-agentel-test--with-workspace (bindings &rest body)
  "BINDINGS の (ROOT OUTSIDE) に専用作業領域と領域外を束縛して BODY を実行する。"
  (declare (indent 1))
  (let ((root (nth 0 bindings))
        (outside (nth 1 bindings)))
    `(let* ((,root (file-name-as-directory
                    (file-truename (make-temp-file "chelly-workspace-" t))))
            (,outside (file-name-as-directory
                       (file-truename (make-temp-file "chelly-outside-" t))))
            (warashi-chelly-workspace-root ,root))
       (unwind-protect
           (progn ,@body)
         (delete-directory ,root t)
         (delete-directory ,outside t)))))

(defmacro warashi-agentel-test--with-session (bindings &rest body)
  "BINDINGS の (SESSION BUFFER) に session と buffer を束縛して BODY を実行する。"
  (declare (indent 1))
  (let ((session (nth 0 bindings))
        (buffer (nth 1 bindings)))
    `(let* ((,session (agentel-session-create :cwd temporary-file-directory))
            (,buffer (generate-new-buffer "*agentel: test*")))
       (setf (agentel-session-buffer ,session) ,buffer)
       (unwind-protect
           (progn ,@body)
         (agentel-session-remove ,session)
         (kill-buffer ,buffer)))))

(ert-deftest warashi-agentel-test-start-options ()
  (warashi-agentel-test--with-workspace (root _outside)
    (let* ((default-directory root)
           (captured (warashi-agentel-test--capture-start
                       (warashi-agentel--start 'claude "opus" "low"))))
      (should (equal root (plist-get captured :cwd)))
      (should (eq 'claude (plist-get captured :agent)))
      (should (equal "opus" (plist-get captured :model)))
      (should (equal "low" (plist-get captured :effort)))
      ;; 表示しないのは、起動を投げた後に window を取り返されないため。
      (should (plist-member captured :display))
      (should-not (plist-get captured :display)))))

(ert-deftest warashi-agentel-test-start-passes-extra-options ()
  (warashi-agentel-test--with-workspace (root _outside)
    (let* ((default-directory root)
           (captured (warashi-agentel-test--capture-start
                       (warashi-agentel--start 'claude "opus" "low" :handoff "fix"))))
      (should (equal "fix" (plist-get captured :handoff))))))

(ert-deftest warashi-agentel-test-start-inside-workspace-uses-real-path ()
  (warashi-agentel-test--with-workspace (root outside)
    (let* ((clone (expand-file-name "owner/repository/clone/" root))
           (alias (expand-file-name "workspace" outside)))
      (make-directory clone t)
      (make-symbolic-link root alias)
      (dolist (directory (list root clone
                               (expand-file-name "owner/repository/clone/" alias)))
        (let* ((default-directory (file-name-as-directory directory))
               (captured (warashi-agentel-test--capture-start
                           (warashi-agentel--start 'claude "opus" "low"))))
          (should (equal (file-truename default-directory)
                         (plist-get captured :cwd))))))))

(ert-deftest warashi-agentel-test-start-refuses-symlink-escape ()
  (warashi-agentel-test--with-workspace (root outside)
    (let ((escape (expand-file-name "escape" root)))
      (make-symbolic-link outside escape)
      (let ((default-directory (file-name-as-directory escape))
            (started nil))
        (cl-letf (((symbol-function 'agentel-start)
                   (lambda (&rest _) (setq started t))))
          (should-error (warashi-agentel--start 'claude "opus" "low")
                        :type 'user-error))
        ;; 起動後に拒否すると、中身の無い session buffer が残る。
        (should-not started)))))

(ert-deftest warashi-agentel-test-start-refuses-outside-workspace ()
  (warashi-agentel-test--with-workspace (_root outside)
    (let ((default-directory outside)
          (started nil))
      (cl-letf (((symbol-function 'agentel-start)
                 (lambda (&rest _) (setq started t))))
        (should-error (warashi-agentel--start 'claude "opus" "low")
                      :type 'user-error))
      (should-not started))))

(ert-deftest warashi-agentel-test-start-refuses-remote ()
  (let ((default-directory "/ssh:example.invalid:/tmp/")
        (started nil))
    (cl-letf (((symbol-function 'agentel-start)
               (lambda (&rest _) (setq started t))))
      (should-error (warashi-agentel--start 'claude "opus" "low")
                    :type 'user-error))
    (should-not started)))

(ert-deftest warashi-agentel-test-define-claude-variants ()
  (let ((warashi-agentel-variants nil))
    (warashi-agentel-define-claude-variants
     (warashi-agentel-test-variant "test-model" "high"))
    (should (commandp 'warashi-agentel-claude-warashi-agentel-test-variant))
    (warashi-agentel-test--with-session (session _buffer)
      (let ((args nil))
        (cl-letf (((symbol-function 'warashi-agentel--start)
                   (lambda (&rest a) (setq args a) session)))
          (funcall 'eshell/claude-warashi-agentel-test-variant))
        (should (equal '(claude "test-model" "high") args))
        (cl-letf (((symbol-function 'warashi-agentel--start)
                   (lambda (&rest a) (setq args a) session)))
          (funcall 'warashi-agentel-claude-warashi-agentel-test-variant :handoff "fix"))
        (should (equal '(claude "test-model" "high" :handoff "fix") args))))))

(ert-deftest warashi-agentel-test-eshell-reports-started-session ()
  (let ((warashi-agentel-variants nil))
    (warashi-agentel-define-claude-variants
     (warashi-agentel-test-variant "test-model" "high"))
    (warashi-agentel-test--with-session (session _buffer)
      (cl-letf (((symbol-function 'warashi-agentel--start)
                 (lambda (&rest _) session)))
        (should (equal "claude-warashi-agentel-test-variant: started *agentel: test*"
                       (funcall 'eshell/claude-warashi-agentel-test-variant)))))))

(ert-deftest warashi-agentel-test-variants-registered ()
  (let ((warashi-agentel-variants nil))
    (warashi-agentel-define-claude-variants
     (warashi-agentel-test-first "test-model" "high")
     (warashi-agentel-test-second "test-model" "low"))
    (should (equal
             '(("claude-warashi-agentel-test-first"
                . warashi-agentel-claude-warashi-agentel-test-first)
               ("claude-warashi-agentel-test-second"
                . warashi-agentel-claude-warashi-agentel-test-second))
             warashi-agentel-variants))))

(ert-deftest warashi-agentel-test-variants-not-duplicated ()
  (let ((warashi-agentel-variants nil))
    (warashi-agentel-define-claude-variants
     (warashi-agentel-test-redefined "test-model" "high"))
    (warashi-agentel-define-claude-variants
     (warashi-agentel-test-redefined "other-model" "low"))
    (should (equal 1 (length warashi-agentel-variants)))))

(ert-deftest warashi-agentel-test-project-switch-starts-and-reopens ()
  (let ((warashi-agentel-variants
         '(("claude-test" . warashi-agentel-test--variant-command)))
        (started nil)
        (reopened nil)
        (project-current-directory-override "/tmp/warashi-agentel-test/"))
    (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "claude-test"))
              ((symbol-function 'warashi-agentel-test--variant-command)
               (lambda () (setq started t)))
              ((symbol-function 'project-switch-project)
               (lambda (dir) (setq reopened dir))))
      (warashi-agentel-project-switch))
    (should started)
    (should (equal "/tmp/warashi-agentel-test/" reopened))))

(ert-deftest warashi-agentel-test-project-switch-starts-in-selected-project ()
  (let ((warashi-agentel-variants
         '(("claude-test" . warashi-agentel-test--variant-command)))
        (started-in nil)
        (default-directory "/tmp/warashi-agentel-test-origin/")
        (project-current-directory-override "/tmp/warashi-agentel-test/"))
    (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "claude-test"))
              ((symbol-function 'warashi-agentel-test--variant-command)
               (lambda () (setq started-in default-directory)))
              ((symbol-function 'project-switch-project) #'ignore))
      (warashi-agentel-project-switch))
    (should (equal "/tmp/warashi-agentel-test/" started-in))))

(ert-deftest warashi-agentel-test-project-switch-outside-dispatch ()
  (let ((warashi-agentel-variants
         '(("claude-test" . warashi-agentel-test--variant-command)))
        (started nil)
        (reopened nil)
        (project-current-directory-override nil))
    (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "claude-test"))
              ((symbol-function 'warashi-agentel-test--variant-command)
               (lambda () (setq started t)))
              ((symbol-function 'project-switch-project)
               (lambda (dir) (setq reopened dir))))
      (warashi-agentel-project-switch))
    (should started)
    (should-not reopened)))

(ert-deftest warashi-agentel-test-project-switch-web-starts-with-web-profile ()
  (let ((warashi-agentel-variants
         '(("claude-test" . warashi-agentel-test--variant-command)))
        (started nil)
        (project-current-directory-override nil))
    (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "claude-test"))
              ((symbol-function 'warashi-agentel-test--variant-command)
               (lambda (&rest options) (setq started (list options)))))
      (warashi-agentel-project-switch-web)
      (should (equal '((:profile "web")) started))
      (let ((current-prefix-arg '(4)))
        (call-interactively #'warashi-agentel-project-switch))
      (should (equal '((:profile "web")) started))
      (call-interactively #'warashi-agentel-project-switch)
      (should (equal '(nil) started)))))

(defmacro warashi-agentel-test--with-chelly (output &rest body)
  "`__complete' に OUTPUT を返す偽の chelly を `exec-path' に置いて BODY を実行する。"
  (declare (indent 1))
  `(let* ((bin (make-temp-file "chelly-bin-" t))
          (exec-path (cons bin exec-path)))
     (unwind-protect
         (progn
           (with-temp-file (expand-file-name "chelly" bin)
             (insert "#!/bin/sh\n"
                     "[ \"$*\" = '__complete --handoff ' ] || exit 1\n"
                     "printf '%s' " (shell-quote-argument ,output) "\n"
                     "echo 'Completion ended with directive: ShellCompDirectiveNoFileComp' >&2\n"))
           (set-file-modes (expand-file-name "chelly" bin) #o755)
           ,@body)
       (delete-directory bin t))))

(ert-deftest warashi-agentel-test-handoff-candidates-come-from-chelly-completion ()
  (warashi-agentel-test--with-chelly
      "fix\tgithub.com/example/app, github.com/acme/lib\nログイン\tgithub.com/acme/lib\n:4\n"
    (should (equal '(("fix" . "github.com/example/app, github.com/acme/lib")
                     ("ログイン" . "github.com/acme/lib"))
                   (warashi-agentel-handoff-candidates))))
  (warashi-agentel-test--with-chelly ":4\n"
    (should-not (warashi-agentel-handoff-candidates))))

(ert-deftest warashi-agentel-test-handoff-starts-variant-in-handoff-directory ()
  (warashi-agentel-test--with-workspace (root _outside)
    (let* ((handoff-dir (expand-file-name "github.com/example/repo/repo/" root))
           (warashi-agentel-handoff-directory handoff-dir)
           (warashi-agentel-variants
            '(("claude-test" . warashi-agentel-test--variant-command)))
           (offered nil)
           (started nil))
      (make-directory handoff-dir t)
      (cl-letf (((symbol-function 'warashi-agentel-handoff-candidates)
                 (lambda () '(("fix" . "github.com/acme/lib"))))
                ((symbol-function 'completing-read)
                 (lambda (prompt collection _predicate require-match &rest _)
                   (if (string-prefix-p "Handoff" prompt)
                       (progn
                         (setq offered (list (all-completions "" collection)
                                             require-match))
                         "fix")
                     "claude-test")))
                ((symbol-function 'warashi-agentel-test--variant-command)
                 (lambda (&rest options)
                   (setq started (cons default-directory options)))))
        (call-interactively #'warashi-agentel-handoff))
      (should (equal '(("fix") t) offered))
      (should (equal (list handoff-dir :handoff "fix" :project "fix (handoff)")
                     started)))))

(ert-deftest warashi-agentel-test-handoff-with-prefix-starts-with-web-profile ()
  (warashi-agentel-test--with-workspace (root _outside)
    (let* ((handoff-dir (expand-file-name "github.com/example/repo/repo/" root))
           (warashi-agentel-handoff-directory handoff-dir)
           (warashi-agentel-variants
            '(("claude-test" . warashi-agentel-test--variant-command)))
           (current-prefix-arg '(4))
           (started nil))
      (make-directory handoff-dir t)
      (cl-letf (((symbol-function 'warashi-agentel-handoff-candidates)
                 (lambda () '(("fix" . "github.com/acme/lib"))))
                ((symbol-function 'completing-read)
                 (lambda (prompt &rest _)
                   (if (string-prefix-p "Handoff" prompt) "fix" "claude-test")))
                ((symbol-function 'warashi-agentel-test--variant-command)
                 (lambda (&rest options) (setq started options))))
        (call-interactively #'warashi-agentel-handoff))
      (should (equal '(:handoff "fix" :project "fix (handoff)" :profile "web")
                     started)))))

(ert-deftest warashi-agentel-test-handoff-without-clones-does-not-ask ()
  (let ((asked nil))
    (cl-letf (((symbol-function 'warashi-agentel-handoff-candidates) #'ignore)
              ((symbol-function 'completing-read)
               (lambda (&rest _) (setq asked t) "")))
      (should-error (call-interactively #'warashi-agentel-handoff) :type 'user-error))
    (should-not asked)))

(ert-deftest warashi-agentel-test-handoff-requires-name ()
  (let ((started nil))
    (cl-letf (((symbol-function 'warashi-agentel-test--variant-command)
               (lambda (&rest _) (setq started t))))
      (should-error (warashi-agentel-handoff "" #'warashi-agentel-test--variant-command)
                    :type 'user-error))
    (should-not started)))

(ert-deftest warashi-agentel-test-command-prefix-routes-by-directory ()
  (warashi-agentel-test--with-workspace (root outside)
    (should (equal '("chelly" "run" "--")
                   (warashi-agentel-command-prefix (list :cwd root))))
    (should-error (warashi-agentel-command-prefix (list :cwd outside))
                  :type 'user-error)))

(ert-deftest warashi-agentel-test-command-prefix-names-session-after-project ()
  (warashi-agentel-test--with-workspace (root _outside)
    (let ((clone (expand-file-name "repository/clone/" root)))
      (make-directory (expand-file-name ".git" clone) t)
      (unwind-protect
          (progn
            (warashi-chelly-workspace-install-project-name)
            (should (equal '("chelly" "run" "--" "env"
                             "CLAUDE_CODE_SESSION_NAME=repository / clone (chelly)")
                           (warashi-agentel-command-prefix (list :cwd clone)))))
        (advice-remove 'project-name #'warashi-chelly-workspace--project-name)))))

(ert-deftest warashi-agentel-test-command-prefix-collects-handoff-clones ()
  (warashi-agentel-test--with-workspace (root _outside)
    (should (equal '("chelly" "--handoff" "fix" "run" "--" "env"
                     "CLAUDE_CODE_SESSION_NAME=fix (handoff)")
                   (warashi-agentel-command-prefix
                    (list :cwd root :handoff "fix" :project "fix (handoff)"))))))

(ert-deftest warashi-agentel-test-command-prefix-selects-profile ()
  (warashi-agentel-test--with-workspace (root _outside)
    (should (equal '("chelly" "--profile" "web" "run" "--")
                   (warashi-agentel-command-prefix (list :cwd root :profile "web"))))
    (should (equal '("chelly" "--profile" "web" "--handoff" "fix" "run" "--" "env"
                     "CLAUDE_CODE_SESSION_NAME=fix (handoff)")
                   (warashi-agentel-command-prefix
                    (list :cwd root :profile "web" :handoff "fix"
                          :project "fix (handoff)"))))))

(ert-deftest warashi-agentel-test-command-prefix-refuses-symlink-escape ()
  (warashi-agentel-test--with-workspace (root outside)
    (let ((escape (expand-file-name "escape" root)))
      (make-symbolic-link outside escape)
      (should-error (warashi-agentel-command-prefix
                     (list :cwd (file-name-as-directory escape)))
                    :type 'user-error))))

(ert-deftest warashi-agentel-test-handoff-requires-handoff-directory ()
  (let ((warashi-agentel-handoff-directory nil)
        (started nil))
    (should-error (warashi-agentel-handoff "fix" (lambda (&rest _) (setq started t)))
                  :type 'user-error)
    (should-not started)))

(provide 'warashi-agentel-test)
;;; warashi-agentel-test.el ends here
