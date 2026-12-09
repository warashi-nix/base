;;; warashi-chelly-handoff-session-test.el --- 横断セッションの一括作成のテスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'warashi-chelly-handoff-session)

(defvar warashi-chelly-handoff-session-test--calls nil
  "差し替えた関数の呼び出し。(name . args) を積む。")

(defvar warashi-chelly-handoff-session-test--available t
  "`warashi-chelly-workspace-available-p' が返す値。")

(defvar warashi-chelly-handoff-session-test--clones nil
  "repository ごとの既存 clone。(REPOSITORY . ((NAME . DIRECTORY)...)) の一覧。")

(defvar warashi-chelly-handoff-session-test--failing nil
  "create が失敗する repository。")

(defvar warashi-chelly-handoff-session-test--collectable '("fix")
  "作った後に集められる handoff 名。")

(defmacro warashi-chelly-handoff-session-test--with-sources (&rest body)
  "git-wit・chelly-handoff・agentel を固定して BODY を実行する。"
  (declare (indent 0))
  `(let ((warashi-chelly-handoff-session-test--calls nil))
     (cl-letf (((symbol-function 'warashi-chelly-workspace-available-p)
                (lambda () warashi-chelly-handoff-session-test--available))
               ((symbol-function 'warashi-chelly-workspace-list)
                (lambda (repository)
                  (cdr (assoc repository warashi-chelly-handoff-session-test--clones))))
               ((symbol-function 'warashi-git-wit-add)
                (lambda (repository memo)
                  (push (list 'git-wit-add repository memo)
                        warashi-chelly-handoff-session-test--calls)
                  (concat repository "wt")))
               ((symbol-function 'warashi-chelly-workspace-create)
                (lambda (repository name)
                  (push (list 'chelly-create repository name)
                        warashi-chelly-handoff-session-test--calls)
                  (when (member repository warashi-chelly-handoff-session-test--failing)
                    (user-error "create failed"))
                  (format "/var/lib/chelly/%s/" name)))
               ((symbol-function 'warashi-agentel-handoff-candidates)
                (lambda ()
                  (mapcar (lambda (name) (cons name "github.com/acme/lib"))
                          warashi-chelly-handoff-session-test--collectable)))
               ((symbol-function 'warashi-agentel-handoff)
                (lambda (name command)
                  (push (list 'handoff name command)
                        warashi-chelly-handoff-session-test--calls))))
       ,@body)))

(defun warashi-chelly-handoff-session-test--calls ()
  "呼び出しを起きた順で返す。"
  (reverse warashi-chelly-handoff-session-test--calls))

(ert-deftest warashi-chelly-handoff-session-test-creates-in-each-repository-and-starts ()
  (warashi-chelly-handoff-session-test--with-sources
    (warashi-chelly-handoff-session "fix" '("/home/user/ghq/app/" "/home/user/ghq/lib/")
                                    nil 'claude)
    (should (equal '((chelly-create "/home/user/ghq/app/" "fix")
                     (chelly-create "/home/user/ghq/lib/" "fix")
                     (handoff "fix" claude))
                   (warashi-chelly-handoff-session-test--calls)))))

(ert-deftest warashi-chelly-handoff-session-test-worktree-is-the-base ()
  (warashi-chelly-handoff-session-test--with-sources
    (warashi-chelly-handoff-session "fix" '("/home/user/ghq/app/") t 'claude)
    (should (equal '((git-wit-add "/home/user/ghq/app/" "fix")
                     (chelly-create "/home/user/ghq/app/wt/" "fix")
                     (handoff "fix" claude))
                   (warashi-chelly-handoff-session-test--calls)))))

(ert-deftest warashi-chelly-handoff-session-test-reuses-existing-clone ()
  (let ((warashi-chelly-handoff-session-test--clones
         '(("/home/user/ghq/app/" ("fix" . "/var/lib/chelly/app/fix/")))))
    (warashi-chelly-handoff-session-test--with-sources
      (warashi-chelly-handoff-session "fix" '("/home/user/ghq/app/" "/home/user/ghq/lib/")
                                      t 'claude)
      (should (equal '((git-wit-add "/home/user/ghq/lib/" "fix")
                       (chelly-create "/home/user/ghq/lib/wt/" "fix")
                       (handoff "fix" claude))
                     (warashi-chelly-handoff-session-test--calls))))))

(ert-deftest warashi-chelly-handoff-session-test-stops-at-failed-repository ()
  (let ((warashi-chelly-handoff-session-test--failing '("/home/user/ghq/app/")))
    (warashi-chelly-handoff-session-test--with-sources
      (should-error (warashi-chelly-handoff-session
                     "fix" '("/home/user/ghq/app/" "/home/user/ghq/lib/") nil 'claude)
                    :type 'user-error)
      (should (equal '((chelly-create "/home/user/ghq/app/" "fix"))
                     (warashi-chelly-handoff-session-test--calls))))))

(ert-deftest warashi-chelly-handoff-session-test-refuses-before-creating ()
  (dolist (case '(("" ("/home/user/ghq/app/") t)
                  ("fix" nil t)
                  ("fix" ("/home/user/ghq/app/") nil)))
    (let ((warashi-chelly-handoff-session-test--available (nth 2 case)))
      (warashi-chelly-handoff-session-test--with-sources
        (should-error (warashi-chelly-handoff-session (nth 0 case) (nth 1 case) t 'claude)
                      :type 'user-error)
        (should-not warashi-chelly-handoff-session-test--calls)))))

(ert-deftest warashi-chelly-handoff-session-test-refuses-name-not-collected ()
  (let ((warashi-chelly-handoff-session-test--collectable nil))
    (warashi-chelly-handoff-session-test--with-sources
      (should-error (warashi-chelly-handoff-session "main" '("/home/user/ghq/app/")
                                                    nil 'claude)
                    :type 'user-error)
      (should-not (assq 'handoff warashi-chelly-handoff-session-test--calls)))))

(ert-deftest warashi-chelly-handoff-session-test-repositories-come-from-ghq ()
  (let* ((bin (make-temp-file "ghq-bin-" t))
         (exec-path (cons bin exec-path)))
    (unwind-protect
        (progn
          (with-temp-file (expand-file-name "ghq" bin)
            (insert "#!/bin/sh\n"
                    "[ \"$*\" = 'list -p' ] || exit 1\n"
                    "printf '/home/user/ghq/app\\n/home/user/ghq/lib\\n'\n"
                    "echo notice >&2\n"))
          (set-file-modes (expand-file-name "ghq" bin) #o755)
          (should (equal '("/home/user/ghq/app/" "/home/user/ghq/lib/")
                         (warashi-chelly-handoff-session--repositories))))
      (delete-directory bin t))))

(provide 'warashi-chelly-handoff-session-test)
;;; warashi-chelly-handoff-session-test.el ends here
