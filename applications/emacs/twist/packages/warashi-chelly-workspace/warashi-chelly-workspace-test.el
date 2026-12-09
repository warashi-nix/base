;;; warashi-chelly-workspace-test.el --- 専用作業領域のテスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'warashi-chelly-workspace)

(defmacro warashi-chelly-workspace-test--with-root (root &rest body)
  "一時ディレクトリを root にして BODY を実行し、後で消す。
ROOT はその一時ディレクトリを束縛する変数名。"
  (declare (indent 1))
  `(let* ((,root (make-temp-file "chelly-workspace-" t))
          (warashi-chelly-workspace-root ,root))
     (unwind-protect
         (progn ,@body)
       (delete-directory ,root t))))

(defconst warashi-chelly-workspace-test--project "github.com/example/repo"
  "テストで使う ghq の path。")

(defun warashi-chelly-workspace-test--clone (root id &optional project)
  "ROOT の下に PROJECT の ID の clone を作り、場所を返す。"
  (let ((clone (expand-file-name
                (concat (or project warashi-chelly-workspace-test--project) "/" id)
                root)))
    (make-directory (expand-file-name ".git" clone) t)
    clone))

(ert-deftest warashi-chelly-workspace-test-parse-clone ()
  (warashi-chelly-workspace-test--with-root root
    (let ((clone (warashi-chelly-workspace-test--clone root "main")))
      (make-directory (expand-file-name "sub" clone) t)
      (make-directory (expand-file-name "deps/lib/.git" clone) t)
      (should (equal (cons warashi-chelly-workspace-test--project "main")
                     (warashi-chelly-workspace-parse clone)))
      (should (equal (cons warashi-chelly-workspace-test--project "main")
                     (warashi-chelly-workspace-parse (file-name-as-directory clone))))
      (dolist (place '("github.com" "github.com/example" "github.com/example/repo"))
        (should-not (warashi-chelly-workspace-parse (expand-file-name place root))))
      (should-not (warashi-chelly-workspace-parse (expand-file-name "sub" clone)))
      (should-not (warashi-chelly-workspace-parse (expand-file-name "deps/lib" clone)))
      (should-not (warashi-chelly-workspace-parse root)))))

(defconst warashi-chelly-workspace-test--hex-id
  "x-e383ade382b0e382a4e383b320e4bfaee6ada3"
  "\"ログイン 修正\" の ID。")

(ert-deftest warashi-chelly-workspace-test-parse-decodes-hex-id ()
  (warashi-chelly-workspace-test--with-root root
    (let ((clone (warashi-chelly-workspace-test--clone
                  root warashi-chelly-workspace-test--hex-id))
          (ascii (warashi-chelly-workspace-test--clone root "x-zz")))
      (should (equal (cons warashi-chelly-workspace-test--project "ログイン 修正")
                     (warashi-chelly-workspace-parse clone)))
      (should (equal (cons warashi-chelly-workspace-test--project "x-zz")
                     (warashi-chelly-workspace-parse ascii))))))

(ert-deftest warashi-chelly-workspace-test-parse-outside ()
  (warashi-chelly-workspace-test--with-root root
    (let ((outside (make-temp-file "chelly-outside-" t)))
      (unwind-protect
          (should-not (warashi-chelly-workspace-parse
                       (warashi-chelly-workspace-test--clone outside "main")))
        (delete-directory outside t)))
    (should-not (warashi-chelly-workspace-parse
                 "/ssh:remote:/srv/chelly-workspaces/github.com/example/repo/main/"))))

(ert-deftest warashi-chelly-workspace-test-parse-resolves-symlink ()
  (warashi-chelly-workspace-test--with-root root
    (let ((link (concat (make-temp-file "chelly-link-") "-dir")))
      (warashi-chelly-workspace-test--clone root "main")
      (make-symbolic-link root link)
      (unwind-protect
          (should (equal (cons warashi-chelly-workspace-test--project "main")
                         (warashi-chelly-workspace-parse
                          (expand-file-name
                           (concat warashi-chelly-workspace-test--project "/main") link))))
        (delete-file link)))))

(defmacro warashi-chelly-workspace-test--with-project-name (&rest body)
  "project 名の差し替えを有効にして BODY を実行し、後で外す。"
  (declare (indent 0))
  `(unwind-protect
       (progn
         (warashi-chelly-workspace-install-project-name)
         ,@body)
     (advice-remove 'project-name #'warashi-chelly-workspace--project-name)))

(defun warashi-chelly-workspace-test--project-name (directory)
  "DIRECTORY を含む project の名前を返す。"
  (let ((default-directory (file-name-as-directory directory)))
    (project-name (project-current))))

(ert-deftest warashi-chelly-workspace-test-project-name-includes-repository ()
  (warashi-chelly-workspace-test--with-root root
    (let ((clone (warashi-chelly-workspace-test--clone root "main"))
          (other (warashi-chelly-workspace-test--clone
                  root "main" "github.com/example/other")))
      (make-directory (expand-file-name "sub" clone))
      (warashi-chelly-workspace-test--with-project-name
        (should (equal "repo / main (chelly)"
                       (warashi-chelly-workspace-test--project-name clone)))
        (should (equal "repo / main (chelly)"
                       (warashi-chelly-workspace-test--project-name
                        (expand-file-name "sub" clone))))
        (should (equal "other / main (chelly)"
                       (warashi-chelly-workspace-test--project-name other)))))))

(ert-deftest warashi-chelly-workspace-test-project-name-decodes-hex-id ()
  (warashi-chelly-workspace-test--with-root root
    (let ((clone (warashi-chelly-workspace-test--clone
                  root warashi-chelly-workspace-test--hex-id)))
      (warashi-chelly-workspace-test--with-project-name
        (should (equal "repo / ログイン 修正 (chelly)"
                       (warashi-chelly-workspace-test--project-name clone)))))))

(ert-deftest warashi-chelly-workspace-test-project-name-leaves-others ()
  (warashi-chelly-workspace-test--with-root root
    (let ((outside (make-temp-file "chelly-outside-" t)))
      (unwind-protect
          (progn
            (dolist (directory (list (expand-file-name "repo" root)
                                     (expand-file-name "main" outside)))
              (make-directory (expand-file-name ".git" directory) t))
            (warashi-chelly-workspace-test--with-project-name
              (should (equal "repo"
                             (warashi-chelly-workspace-test--project-name
                              (expand-file-name "repo" root))))
              (should (equal "main"
                             (warashi-chelly-workspace-test--project-name
                              (expand-file-name "main" outside))))))
        (delete-directory outside t)))))

(ert-deftest warashi-chelly-workspace-test-project-name-skips-remote ()
  (warashi-chelly-workspace-test--with-project-name
    (cl-letf (((symbol-function 'file-truename)
               (lambda (&rest _) (ert-fail "file-truename was called for a remote project"))))
      (should (equal "main"
                     (project-name
                      '(vc Git "/ssh:remote:/srv/chelly-workspaces/github.com/example/repo/main/")))))))

(defvar warashi-chelly-workspace-test--output ""
  "stub した chelly-handoff の出力。")

(defvar warashi-chelly-workspace-test--calls nil
  "stub した call-process の呼び出し。(default-directory program . args)。")

(defmacro warashi-chelly-workspace-test--with-handoff (status &rest body)
  "chelly-handoff と専用領域が在って STATUS で終わる状況で BODY を実行する。
chelly-handoff は `warashi-chelly-workspace-test--output' を出力する。"
  (declare (indent 1))
  `(let ((warashi-chelly-workspace-test--calls nil)
         (warashi-chelly-workspace-root temporary-file-directory)
         (displayed nil))
     (cl-letf (((symbol-function 'executable-find) (lambda (&rest _) "/bin/chelly-handoff"))
               ((symbol-function 'display-buffer) (lambda (buffer &rest _) (setq displayed buffer)))
               ((symbol-function 'call-process)
                (lambda (program _infile destination _display &rest args)
                  (push (cons default-directory (cons program args))
                        warashi-chelly-workspace-test--calls)
                  (let ((buffer (if (consp destination) (car destination) destination)))
                    (with-current-buffer (if (eq buffer t) (current-buffer) buffer)
                      (insert warashi-chelly-workspace-test--output)))
                  ,status)))
       (ignore displayed)
       ,@body)))

(ert-deftest warashi-chelly-workspace-test-list-clones-of-repository ()
  (warashi-chelly-workspace-test--with-root root
    (let ((place (expand-file-name warashi-chelly-workspace-test--project root)))
      (make-directory (expand-file-name "main" place) t)
      (make-directory (expand-file-name "feature-x" place) t)
      (make-directory (expand-file-name ".hidden" place) t)
      (make-directory (expand-file-name "github.com/example/other/main" root) t)
      (with-temp-file (expand-file-name "note.txt" place))
      (let ((warashi-chelly-workspace-test--output (concat place "\n")))
        (warashi-chelly-workspace-test--with-handoff 0
          (setq warashi-chelly-workspace-root root)
          (should (equal (list (cons "feature-x"
                                     (file-name-as-directory
                                      (expand-file-name "feature-x" place)))
                               (cons "main"
                                     (file-name-as-directory
                                      (expand-file-name "main" place))))
                         (warashi-chelly-workspace-list
                          "/home/user/ghq/github.com/example/repo")))
          (should (equal '(("/home/user/ghq/github.com/example/repo/"
                            "chelly-handoff" "where"))
                         warashi-chelly-workspace-test--calls))))
      (let ((warashi-chelly-workspace-test--output
             (concat (expand-file-name "github.com/example/none" root) "\n")))
        (warashi-chelly-workspace-test--with-handoff 0
          (setq warashi-chelly-workspace-root root)
          (should-not (warashi-chelly-workspace-list
                       "/home/user/ghq/github.com/example/none")))))))

(ert-deftest warashi-chelly-workspace-test-list-decodes-hex-id ()
  (warashi-chelly-workspace-test--with-root root
    (let* ((clone (warashi-chelly-workspace-test--clone
                   root warashi-chelly-workspace-test--hex-id))
           (warashi-chelly-workspace-test--output
            (concat (directory-file-name (file-name-directory clone)) "\n")))
      (warashi-chelly-workspace-test--with-handoff 0
        (setq warashi-chelly-workspace-root root)
        (should (equal (list (cons "ログイン 修正" (file-name-as-directory clone)))
                       (warashi-chelly-workspace-list
                        "/home/user/ghq/github.com/example/repo")))))))

(ert-deftest warashi-chelly-workspace-test-list-without-place ()
  (let ((warashi-chelly-workspace-root "/nonexistent/chelly-workspaces/"))
    (cl-letf (((symbol-function 'executable-find) (lambda (&rest _) "/bin/chelly-handoff"))
              ((symbol-function 'call-process)
               (lambda (&rest _) (ert-fail "chelly-handoff was called"))))
      (should-not (warashi-chelly-workspace-list
                   "/home/user/ghq/github.com/example/repo"))))
  (let ((warashi-chelly-workspace-test--output "chelly-handoff: not under ghq root\n"))
    (warashi-chelly-workspace-test--with-handoff 1
      (should-not (warashi-chelly-workspace-list "/home/user/loose"))
      (should-not (warashi-chelly-workspace-list "/ssh:remote:/home/user/ghq/x"))
      (should (equal 1 (length warashi-chelly-workspace-test--calls))))))

(ert-deftest warashi-chelly-workspace-test-create-runs-handoff-in-repository ()
  (let ((warashi-chelly-workspace-test--output
         (concat "chelly-handoff: submodule deps is not initialized here; not sent\n"
                 "/srv/chelly-workspaces/github.com/example/repo/"
                 warashi-chelly-workspace-test--hex-id "\n")))
    (warashi-chelly-workspace-test--with-handoff 0
      (should (equal (concat "/srv/chelly-workspaces/github.com/example/repo/"
                             warashi-chelly-workspace-test--hex-id "/")
                     (warashi-chelly-workspace-create
                      "/home/user/ghq/github.com/example/repo" "ログイン 修正")))
      (should (equal '(("/home/user/ghq/github.com/example/repo/"
                        "chelly-handoff" "create" "ログイン 修正"))
                     warashi-chelly-workspace-test--calls)))))

(ert-deftest warashi-chelly-workspace-test-create-from-commit ()
  (let ((warashi-chelly-workspace-test--output
         "/srv/chelly-workspaces/github.com/example/repo/pr-12\n"))
    (warashi-chelly-workspace-test--with-handoff 0
      (warashi-chelly-workspace-create
       "/home/user/ghq/github.com/example/repo" "pr-12" "0123abcd")
      (should (equal '(("/home/user/ghq/github.com/example/repo/"
                        "chelly-handoff" "create" "pr-12" "0123abcd"))
                     warashi-chelly-workspace-test--calls)))))

(ert-deftest warashi-chelly-workspace-test-create-signals-on-failure ()
  (warashi-chelly-workspace-test--with-handoff 1
    (should-error (warashi-chelly-workspace-create
                   "/home/user/ghq/github.com/example/repo" "feature-x")
                  :type 'user-error)
    (should (bufferp displayed))))

(ert-deftest warashi-chelly-workspace-test-create-refuses-without-handoff ()
  (cl-letf (((symbol-function 'executable-find) (lambda (&rest _) nil))
            ((symbol-function 'call-process)
             (lambda (&rest _) (ert-fail "chelly-handoff was called"))))
    (should-not (warashi-chelly-workspace-available-p))
    (should-error (warashi-chelly-workspace-create "/home/user/repo" "x") :type 'user-error))
  (let ((warashi-chelly-workspace-root "/nonexistent/chelly-workspaces/"))
    (cl-letf (((symbol-function 'executable-find) (lambda (&rest _) "/bin/chelly-handoff"))
              ((symbol-function 'call-process)
               (lambda (&rest _) (ert-fail "chelly-handoff was called"))))
      (should-not (warashi-chelly-workspace-available-p))
      (should-error (warashi-chelly-workspace-create "/home/user/repo" "x") :type 'user-error)))
  (warashi-chelly-workspace-test--with-handoff 0
    (should-error (warashi-chelly-workspace-create "/ssh:remote:/home/user/repo" "x")
                  :type 'user-error)
    (should-not warashi-chelly-workspace-test--calls)))

(provide 'warashi-chelly-workspace-test)
;;; warashi-chelly-workspace-test.el ends here
