;;; warashi-project-workspace-test.el --- 作業場所の切り替えのテスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'warashi-project-workspace)

(defconst warashi-project-workspace-test--repository
  "/home/user/ghq/github.com/example/repo"
  "本人の repository。consult-ghq は末尾のスラッシュ無しで渡す。")

(defconst warashi-project-workspace-test--worktrees
  '(((id . "a1b2") (memo . "nskk の remap を直す") (path . "/home/user/wt/a1b2")
     (branch . "feature/x") (state . "Active"))
    ((id . "c3d4") (memo . "") (path . "/home/user/wt/c3d4")))
  "`warashi-git-wit-list' が返す一覧。")

(defconst warashi-project-workspace-test--clones
  '(("main" . "/srv/chelly-workspaces/repo/main/"))
  "`warashi-chelly-workspace-list' が返す一覧。")

(defvar warashi-project-workspace-test--calls nil
  "差し替えた関数の呼び出し。(name . args) を積む。")

(defmacro warashi-project-workspace-test--with-sources (&rest body)
  "git-wit と chelly の一覧・作成を固定して BODY を実行する。
作成は名前から決まるパスを返し、呼び出しを `warashi-project-workspace-test--calls' に積む。"
  (declare (indent 0))
  `(let ((warashi-project-workspace-test--calls nil))
     (cl-letf (((symbol-function 'warashi-git-wit-list)
                (lambda (repository)
                  (push (list 'git-wit-list repository) warashi-project-workspace-test--calls)
                  warashi-project-workspace-test--worktrees))
               ((symbol-function 'warashi-chelly-workspace-list)
                (lambda (repository)
                  (push (list 'chelly-list repository) warashi-project-workspace-test--calls)
                  warashi-project-workspace-test--clones))
               ((symbol-function 'warashi-git-wit-add)
                (lambda (repository memo)
                  (push (list 'git-wit-add repository memo) warashi-project-workspace-test--calls)
                  "/home/user/wt/new-id"))
               ((symbol-function 'warashi-chelly-workspace-create)
                (lambda (repository name)
                  (push (list 'chelly-create repository name) warashi-project-workspace-test--calls)
                  (format "/srv/chelly-workspaces/repo/%s/" name))))
       ,@body)))

(defun warashi-project-workspace-test--labels (candidates)
  "CANDIDATES の表示文字列 (tofu 抜き) を返す。"
  (mapcar (lambda (candidate) (substring-no-properties candidate 0 (1- (length candidate))))
          candidates))

(ert-deftest warashi-project-workspace-test-candidates-order-and-kind ()
  (warashi-project-workspace-test--with-sources
    (let* ((candidates (warashi-project-workspace--candidates
                        (concat warashi-project-workspace-test--repository "/")))
           (workspaces (mapcar #'warashi-project-workspace--workspace candidates)))
      (should (equal '("repo" "nskk の remap を直す" "c3d4" "main")
                     (warashi-project-workspace-test--labels candidates)))
      (should (equal '(repository worktree worktree chelly)
                     (mapcar (lambda (w) (plist-get w :kind)) workspaces)))
      (should (equal (list (concat warashi-project-workspace-test--repository "/")
                           "/home/user/wt/a1b2/"
                           "/home/user/wt/c3d4/"
                           "/srv/chelly-workspaces/repo/main/")
                     (mapcar (lambda (w) (plist-get w :directory)) workspaces)))
      (should (member (list 'git-wit-list (concat warashi-project-workspace-test--repository "/"))
                      warashi-project-workspace-test--calls)))))

(ert-deftest warashi-project-workspace-test-candidates-same-label-are-distinct ()
  (let ((warashi-project-workspace-test--worktrees
         '(((id . "id-1") (memo . "main") (path . "/home/user/wt/id-1"))
           ((id . "id-2") (memo . "main") (path . "/home/user/wt/id-2")))))
    (warashi-project-workspace-test--with-sources
      (let ((candidates (warashi-project-workspace--candidates
                         warashi-project-workspace-test--repository)))
        (should (equal 4 (length (seq-uniq candidates))))))))

(ert-deftest warashi-project-workspace-test-annotate-and-group ()
  (warashi-project-workspace-test--with-sources
    (let ((candidates (warashi-project-workspace--candidates
                       warashi-project-workspace-test--repository)))
      (should-not (warashi-project-workspace--annotate (nth 0 candidates)))
      (should (string-match-p "feature/x | Active | a1b2"
                              (warashi-project-workspace--annotate (nth 1 candidates))))
      (should (string-match-p "detached | - | c3d4"
                              (warashi-project-workspace--annotate (nth 2 candidates))))
      (should (equal '("repository" "git-wit worktree" "git-wit worktree" "chelly clone")
                     (mapcar (lambda (c) (warashi-project-workspace--group c nil)) candidates)))
      (should (equal (nth 1 candidates)
                     (warashi-project-workspace--group (nth 1 candidates) t))))))

(defmacro warashi-project-workspace-test--with-selection (selector &rest body)
  "consult の選択を SELECTOR で決め、切り替え先を `switched' に束縛して BODY を実行する。
SELECTOR は候補リストを受け取り、候補か入力文字列を返す関数。"
  (declare (indent 1))
  `(let ((switched nil))
     (cl-letf (((symbol-function 'consult--read)
                (lambda (candidates &rest options)
                  (funcall (plist-get options :lookup)
                           (funcall ,selector candidates) candidates)))
               ((symbol-function 'project-switch-project)
                (lambda (directory) (setq switched directory))))
       ,@body)))

(ert-deftest warashi-project-workspace-test-switch-to-existing ()
  (warashi-project-workspace-test--with-sources
    (warashi-project-workspace-test--with-selection (lambda (candidates) (nth 1 candidates))
      (warashi-project-workspace-switch warashi-project-workspace-test--repository)
      (should (equal "/home/user/wt/a1b2/" switched)))
    (warashi-project-workspace-test--with-selection (lambda (candidates) (nth 3 candidates))
      (warashi-project-workspace-switch warashi-project-workspace-test--repository)
      (should (equal "/srv/chelly-workspaces/repo/main/" switched)))
    (should-not (seq-some (lambda (call) (memq (car call) '(git-wit-add chelly-create)))
                          warashi-project-workspace-test--calls))))

(ert-deftest warashi-project-workspace-test-switch-default-is-repository ()
  (warashi-project-workspace-test--with-sources
    (cl-letf (((symbol-function 'consult--read)
               (lambda (candidates &rest options)
                 (funcall (plist-get options :lookup)
                          (plist-get options :default) candidates)))
              ((symbol-function 'project-switch-project) #'identity))
      (should (equal (concat warashi-project-workspace-test--repository "/")
                     (warashi-project-workspace-switch
                      warashi-project-workspace-test--repository))))))

(ert-deftest warashi-project-workspace-test-switch-creates-worktree ()
  (warashi-project-workspace-test--with-sources
    (cl-letf (((symbol-function 'warashi-chelly-workspace-available-p) (lambda () t))
              ((symbol-function 'read-multiple-choice)
               (lambda (&rest _) '(?w "git-wit worktree"))))
      (warashi-project-workspace-test--with-selection (lambda (_) "新しい作業")
        (warashi-project-workspace-switch warashi-project-workspace-test--repository)
        (should (equal "/home/user/wt/new-id/" switched))
        (should (member (list 'git-wit-add
                              (concat warashi-project-workspace-test--repository "/")
                              "新しい作業")
                        warashi-project-workspace-test--calls))))))

(ert-deftest warashi-project-workspace-test-switch-creates-chelly-clone ()
  (warashi-project-workspace-test--with-sources
    (cl-letf (((symbol-function 'warashi-chelly-workspace-available-p) (lambda () t))
              ((symbol-function 'read-multiple-choice)
               (lambda (&rest _) '(?c "chelly clone"))))
      (warashi-project-workspace-test--with-selection (lambda (_) "feature-x")
        (warashi-project-workspace-switch warashi-project-workspace-test--repository)
        (should (equal "/srv/chelly-workspaces/repo/feature-x/" switched))
        (should (member (list 'chelly-create
                              (concat warashi-project-workspace-test--repository "/")
                              "feature-x")
                        warashi-project-workspace-test--calls))))))

(ert-deftest warashi-project-workspace-test-switch-creates-worktree-and-chelly-clone ()
  (warashi-project-workspace-test--with-sources
    (cl-letf (((symbol-function 'warashi-chelly-workspace-available-p) (lambda () t))
              ((symbol-function 'read-multiple-choice)
               (lambda (&rest _) '(?b "both"))))
      (warashi-project-workspace-test--with-selection (lambda (_) "ログイン 修正")
        (warashi-project-workspace-switch warashi-project-workspace-test--repository)
        (should (equal "/srv/chelly-workspaces/repo/ログイン 修正/" switched))
        (should (equal (list (list 'git-wit-add
                                   (concat warashi-project-workspace-test--repository "/")
                                   "ログイン 修正")
                             '(chelly-create "/home/user/wt/new-id/" "ログイン 修正"))
                       (seq-filter (lambda (call)
                                     (memq (car call) '(git-wit-add chelly-create)))
                                   (reverse warashi-project-workspace-test--calls))))))))

(ert-deftest warashi-project-workspace-test-switch-skips-kind-prompt-without-handoff ()
  (warashi-project-workspace-test--with-sources
    (cl-letf (((symbol-function 'warashi-chelly-workspace-available-p) (lambda () nil))
              ((symbol-function 'read-multiple-choice)
               (lambda (&rest _) (ert-fail "kind was asked"))))
      (warashi-project-workspace-test--with-selection (lambda (_) "feature-x")
        (warashi-project-workspace-switch warashi-project-workspace-test--repository)
        (should (equal "/home/user/wt/new-id/" switched))))))

(ert-deftest warashi-project-workspace-test-switch-rejects-blank-input ()
  (warashi-project-workspace-test--with-sources
    (warashi-project-workspace-test--with-selection (lambda (_) "  ")
      (should-error (warashi-project-workspace-switch warashi-project-workspace-test--repository)
                    :type 'user-error)
      (should-not switched))))

(ert-deftest warashi-project-workspace-test-repository-from-common-dir ()
  (should (equal "/home/user/ghq/github.com/example/repo/"
                 (warashi-project-workspace--repository-in
                  "/home/user/ghq/github.com/example/repo/.git")))
  (should (equal "/home/user/ghq/github.com/example/repo/"
                 (warashi-project-workspace--repository-in
                  "/home/user/ghq/github.com/example/repo/.git/")))
  (should-not (warashi-project-workspace--repository-in "/home/user/repo.git"))
  (should-not (warashi-project-workspace--repository-in "")))

(ert-deftest warashi-project-workspace-test-repository-runs-git-in-directory ()
  (let (called)
    (cl-letf (((symbol-function 'process-file)
               (lambda (program _infile _destination _display &rest args)
                 (setq called (cons default-directory (cons program args)))
                 (insert "/home/user/ghq/github.com/example/repo/.git\n")
                 0)))
      (should (equal "/home/user/ghq/github.com/example/repo/"
                     (warashi-project-workspace--repository "/home/user/wt/a1b2/")))
      (should (equal '("/home/user/wt/a1b2/" "git" "rev-parse" "--path-format=absolute"
                       "--git-common-dir")
                     called))))
  (cl-letf (((symbol-function 'process-file)
             (lambda (&rest _) (insert "fatal: not a git repository") 128)))
    (should-error (warashi-project-workspace--repository "/home/user/") :type 'user-error)))

(ert-deftest warashi-project-workspace-test-eshell-opens-selected-workspace ()
  (warashi-project-workspace-test--with-sources
    (let ((command nil))
      (warashi-project-workspace-test--with-selection (lambda (candidates) (nth 3 candidates))
        (cl-letf (((symbol-function 'warashi-project-workspace--repository)
                   (lambda (directory)
                     (should (equal "/home/user/wt/a1b2/" directory))
                     (concat warashi-project-workspace-test--repository "/")))
                  ((symbol-function 'project-switch-project)
                   (lambda (directory)
                     (setq switched directory
                           command project-switch-commands))))
          (let ((default-directory "/home/user/wt/a1b2/"))
            (call-interactively #'warashi-project-workspace-eshell))
          (should (equal "/srv/chelly-workspaces/repo/main/" switched))
          (should (eq 'project-eshell command)))))))

(ert-deftest warashi-project-workspace-test-eshell-creates-missing-workspace ()
  (warashi-project-workspace-test--with-sources
    (cl-letf (((symbol-function 'warashi-chelly-workspace-available-p) (lambda () t))
              ((symbol-function 'read-multiple-choice)
               (lambda (&rest _) '(?c "chelly clone"))))
      (warashi-project-workspace-test--with-selection (lambda (_) "ログイン 修正")
        (warashi-project-workspace-eshell warashi-project-workspace-test--repository)
        (should (equal "/srv/chelly-workspaces/repo/ログイン 修正/" switched))))))

(provide 'warashi-project-workspace-test)
;;; warashi-project-workspace-test.el ends here
