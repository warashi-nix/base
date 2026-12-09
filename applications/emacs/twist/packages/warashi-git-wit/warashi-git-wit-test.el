;;; warashi-git-wit-test.el --- git-wit 呼び出しのテスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'warashi-git-wit)

(defconst warashi-git-wit-test--ls-json
  "[{\"id\":\"a1b2\",\"memo\":\"nskk の remap を直す\",\"path\":\"/home/user/wt/a1b2\",
     \"branch\":null,\"state\":\"Active\"},
    {\"id\":\"c3d4\",\"memo\":\"\",\"path\":\"/home/user/wt/c3d4\"}]"
  "git-wit ls --json の出力を模した fixture。")

(defmacro warashi-git-wit-test--with-process (output status &rest body)
  "git-wit が OUTPUT を出して STATUS で終わる状況で BODY を実行する。
呼び出しの引数は `warashi-git-wit-test--calls' に積む。"
  (declare (indent 2))
  `(let ((warashi-git-wit-test--calls nil))
     (cl-letf (((symbol-function 'process-file)
                (lambda (program _infile _destination _display &rest args)
                  (push (cons default-directory (cons program args))
                        warashi-git-wit-test--calls)
                  (insert ,output)
                  ,status)))
       ,@body)))

(defvar warashi-git-wit-test--calls nil
  "stub した process-file の呼び出し。(default-directory program . args)。")

(ert-deftest warashi-git-wit-test-list-parses-json ()
  (warashi-git-wit-test--with-process warashi-git-wit-test--ls-json 0
    (let ((worktrees (warashi-git-wit-list "/home/user/repo/")))
      (should (= 2 (length worktrees)))
      (let-alist (car worktrees)
        (should (equal .id "a1b2"))
        (should (equal .memo "nskk の remap を直す"))
        (should (equal .path "/home/user/wt/a1b2"))
        (should-not .branch)
        (should (equal .state "Active")))
      (should (equal '(("/home/user/repo/" "git-wit" "ls" "--json"))
                     warashi-git-wit-test--calls)))))

(ert-deftest warashi-git-wit-test-list-falls-back-to-nil ()
  (warashi-git-wit-test--with-process "Error: not a git repository" 1
    (should-not (warashi-git-wit-list "/home/user/")))
  (warashi-git-wit-test--with-process "" 0
    (should-not (warashi-git-wit-list "/home/user/repo/")))
  (warashi-git-wit-test--with-process "not json" 0
    (should-not (warashi-git-wit-list "/home/user/repo/")))
  (warashi-git-wit-test--with-process "{\"memo\":\"x\"}" 0
    (should-not (warashi-git-wit-list "/home/user/repo/")))
  (cl-letf (((symbol-function 'process-file)
             (lambda (&rest _) (signal 'file-missing '("git-wit")))))
    (should-not (warashi-git-wit-list "/home/user/repo/"))))

(ert-deftest warashi-git-wit-test-list-empty ()
  (warashi-git-wit-test--with-process "[]" 0
    (should (equal nil (warashi-git-wit-list "/home/user/repo/")))))

(ert-deftest warashi-git-wit-test-add-returns-path ()
  (warashi-git-wit-test--with-process
      "Preparing worktree (detached HEAD c8ac4f3)\nHEAD is now at c8ac4f3 init\n01a0c30e\t/home/user/wt/01a0c30e\n"
      0
    (should (equal "/home/user/wt/01a0c30e"
                   (warashi-git-wit-add "/home/user/repo/" "試し memo")))
    (should (equal '(("/home/user/repo/" "git-wit" "add" "試し memo"))
                   warashi-git-wit-test--calls))))

(ert-deftest warashi-git-wit-test-add-signals-on-failure ()
  (warashi-git-wit-test--with-process "Error: run add: something" 1
    (let ((err (should-error (warashi-git-wit-add "/home/user/repo/" "m")
                             :type 'user-error)))
      (should (string-match-p "something" (cadr err)))))
  (warashi-git-wit-test--with-process "no tab separated line" 0
    (should-error (warashi-git-wit-add "/home/user/repo/" "m") :type 'user-error)))

(ert-deftest warashi-git-wit-test-memo-of-current-worktree ()
  (warashi-git-wit-test--with-process "ログイン 修正\n" 0
    (should (equal "ログイン 修正" (warashi-git-wit-memo "/home/user/wt/a1b2/")))
    (should (equal '(("/home/user/wt/a1b2/" "git-wit" "memo"))
                   warashi-git-wit-test--calls))))

(ert-deftest warashi-git-wit-test-memo-outside-worktree ()
  (warashi-git-wit-test--with-process "Error: run memo: not in a managed worktree" 1
    (should-not (warashi-git-wit-memo "/home/user/repo/")))
  (warashi-git-wit-test--with-process "\n" 0
    (should-not (warashi-git-wit-memo "/home/user/wt/c3d4/")))
  (cl-letf (((symbol-function 'process-file)
             (lambda (&rest _) (signal 'file-missing '("git-wit")))))
    (should-not (warashi-git-wit-memo "/home/user/wt/a1b2/"))))

(defconst warashi-git-wit-test--worktrees
  '(((id . "a1b2") (memo . "nskk の remap を直す") (path . "/home/user/wt/a1b2"))
    ((id . "c3d4") (memo . "") (path . "/home/user/wt/c3d4"))
    ((id . "e5f6") (path . "/home/user/wt/e5f6")))
  "`warashi-git-wit-list' が返す worktree 一覧を模した fixture。")

(defvar warashi-git-wit-test--list-calls nil
  "`warashi-git-wit-list' が呼ばれたディレクトリ。")

(defmacro warashi-git-wit-test--with-worktrees (worktrees &rest body)
  "git-wit が WORKTREES を返し、repository 名が repo になる状況で BODY を実行する。
`warashi-git-wit-list' を呼んだディレクトリは `warashi-git-wit-test--list-calls'
に積む。project 名の差し替えを有効にし、後で外す。"
  (declare (indent 1))
  `(let ((warashi-git-wit-test--list-calls nil))
     (clrhash warashi-git-wit--project-name-cache)
     (cl-letf (((symbol-function 'warashi-git-wit-list)
                (lambda (directory)
                  (push directory warashi-git-wit-test--list-calls)
                  ,worktrees))
               ((symbol-function 'warashi-git-wit--repository-name)
                (lambda (_directory) "repo")))
       (unwind-protect
           (progn
             (warashi-git-wit-install-project-name)
             ,@body)
         (advice-remove 'project-name #'warashi-git-wit--project-name)))))

(ert-deftest warashi-git-wit-test-memo-in ()
  (should (equal "nskk の remap を直す"
                 (warashi-git-wit--memo-in
                  warashi-git-wit-test--worktrees "/home/user/wt/a1b2/")))
  (should (equal "nskk の remap を直す"
                 (warashi-git-wit--memo-in
                  warashi-git-wit-test--worktrees "/home/user/wt/a1b2"))))

(ert-deftest warashi-git-wit-test-memo-in-unmanaged ()
  (should-not (warashi-git-wit--memo-in
               warashi-git-wit-test--worktrees "/home/user/src/other"))
  (should-not (warashi-git-wit--memo-in
               warashi-git-wit-test--worktrees "/home/user/wt/a1b2/sub"))
  (should-not (warashi-git-wit--memo-in
               warashi-git-wit-test--worktrees "/home/user/wt/c3d4"))
  (should-not (warashi-git-wit--memo-in
               warashi-git-wit-test--worktrees "/home/user/wt/e5f6"))
  (should-not (warashi-git-wit--memo-in nil "/home/user/wt/a1b2")))

(ert-deftest warashi-git-wit-test-repository-name-in ()
  (should (equal "repo"
                 (warashi-git-wit--repository-name-in
                  "/home/user/ghq/github.com/example/repo/.git")))
  (should (equal "repo"
                 (warashi-git-wit--repository-name-in
                  "/home/user/ghq/github.com/example/repo/.git/")))
  (should (equal "repo"
                 (warashi-git-wit--repository-name-in
                  "/home/user/mirrors/repo.git")))
  (should (equal "repo"
                 (warashi-git-wit--repository-name-in
                  "/home/user/mirrors/repo")))
  (should-not (warashi-git-wit--repository-name-in nil))
  (should-not (warashi-git-wit--repository-name-in ""))
  (should-not (warashi-git-wit--repository-name-in "/")))

(ert-deftest warashi-git-wit-test-project-name-uses-memo ()
  (warashi-git-wit-test--with-worktrees warashi-git-wit-test--worktrees
    (should (equal "repo / nskk の remap を直す (wit)"
                   (project-name '(vc Git "/ssh:remote:/home/user/wt/a1b2/"))))
    (should (equal '("/ssh:remote:/home/user/wt/a1b2/")
                   warashi-git-wit-test--list-calls))
    (should (equal "c3d4" (project-name '(vc Git "/ssh:remote:/home/user/wt/c3d4/"))))
    (should (equal "other" (project-name '(vc Git "/ssh:remote:/home/user/src/other/"))))))

(ert-deftest warashi-git-wit-test-project-name-without-repository ()
  (warashi-git-wit-test--with-worktrees warashi-git-wit-test--worktrees
    (cl-letf (((symbol-function 'warashi-git-wit--repository-name)
               (lambda (_directory) nil)))
      (should (equal "nskk の remap を直す (wit)"
                     (project-name '(vc Git "/ssh:remote:/home/user/wt/a1b2/")))))))

(ert-deftest warashi-git-wit-test-project-name-cached ()
  (warashi-git-wit-test--with-worktrees warashi-git-wit-test--worktrees
    (project-name '(vc Git "/ssh:remote:/home/user/wt/a1b2/"))
    (project-name '(vc Git "/ssh:remote:/home/user/wt/a1b2/"))
    (project-name '(vc Git "/ssh:remote:/home/user/wt/c3d4/"))
    (project-name '(vc Git "/ssh:remote:/home/user/wt/c3d4/"))
    (should (equal 2 (length warashi-git-wit-test--list-calls)))))

(provide 'warashi-git-wit-test)
;;; warashi-git-wit-test.el ends here
