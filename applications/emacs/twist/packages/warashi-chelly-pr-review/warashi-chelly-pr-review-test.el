;;; warashi-chelly-pr-review-test.el --- PR レビュー用の handoff のテスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'warashi-chelly-pr-review)

(defconst warashi-chelly-pr-review-test--list-json
  "[{\"number\":12,\"title\":\"Fix login\",\"author\":{\"login\":\"alice\"},\"headRefName\":\"fix-login\",\"isDraft\":false},
    {\"number\":7,\"title\":\"WIP: docs\",\"author\":{\"login\":\"bob\"},\"headRefName\":\"main\",\"isDraft\":true}]"
  "`gh pr list --json' の出力。fork の PR は head の branch 名が base と重なりうる。")

(defvar warashi-chelly-pr-review-test--calls nil
  "差し替えた関数の呼び出し。(name . args) を積む。")

(defvar warashi-chelly-pr-review-test--available t
  "`warashi-chelly-workspace-available-p' が返す値。")

(defvar warashi-chelly-pr-review-test--clones nil
  "`warashi-chelly-workspace-list' が返す一覧。")

(defmacro warashi-chelly-pr-review-test--with-sources (gh &rest body)
  "gh を関数 GH に差し替え、git と chelly を固定して BODY を実行する。"
  (declare (indent 1))
  `(let ((warashi-chelly-pr-review-test--calls nil))
     (cl-letf (((symbol-function 'warashi-chelly-pr-review--gh)
                (lambda (directory &rest args)
                  (push (list 'gh directory args) warashi-chelly-pr-review-test--calls)
                  (apply ,gh args)))
               ((symbol-function 'warashi-chelly-pr-review--git)
                (lambda (directory &rest args)
                  (push (list 'git directory args) warashi-chelly-pr-review-test--calls)
                  ""))
               ((symbol-function 'warashi-chelly-workspace-available-p)
                (lambda () warashi-chelly-pr-review-test--available))
               ((symbol-function 'warashi-chelly-workspace-list)
                (lambda (_repository) warashi-chelly-pr-review-test--clones))
               ((symbol-function 'warashi-chelly-workspace-create)
                (lambda (repository name &optional commit)
                  (push (list 'chelly-create repository name commit)
                        warashi-chelly-pr-review-test--calls)
                  (format "/var/lib/chelly/github.com/o/r/%s/" name))))
       ,@body)))

(defun warashi-chelly-pr-review-test--gh-view (&rest args)
  "`gh pr view' の出力を返す。"
  (pcase args
    (`("pr" "view" . ,_)
     "{\"headRefOid\":\"0123abcd\",\"url\":\"https://github.com/o/r/pull/12\"}\n")
    (_ (ert-fail (format "unexpected gh %S" args)))))

(ert-deftest warashi-chelly-pr-review-test-candidates ()
  (warashi-chelly-pr-review-test--with-sources
      (lambda (&rest _) warashi-chelly-pr-review-test--list-json)
    (let ((candidates (warashi-chelly-pr-review--candidates "/home/user/repo/")))
      (should (equal '("#12 Fix login" "#7 WIP: docs") (mapcar #'car candidates)))
      (should (equal '(12 7) (mapcar (lambda (c) (plist-get (cdr c) :number)) candidates)))
      (should (equal "alice | fix-login"
                     (plist-get (cdr (nth 0 candidates)) :annotation)))
      (should (equal "bob | main | draft"
                     (plist-get (cdr (nth 1 candidates)) :annotation)))
      (should (equal "/home/user/repo/"
                     (nth 1 (car warashi-chelly-pr-review-test--calls)))))))

(ert-deftest warashi-chelly-pr-review-test-create ()
  (warashi-chelly-pr-review-test--with-sources #'warashi-chelly-pr-review-test--gh-view
    (should (equal "/var/lib/chelly/github.com/o/r/pr-12/"
                   (warashi-chelly-pr-review-create "/home/user/repo/" 12)))
    (should (equal '((gh "/home/user/repo/" ("pr" "view" "12" "--json" "headRefOid,url"))
                     (git "/home/user/repo/" ("fetch" "--quiet" "--no-tags"
                                            "https://github.com/o/r" "refs/pull/12/head"))
                     (chelly-create "/home/user/repo/" "pr-12" "0123abcd"))
                   (reverse warashi-chelly-pr-review-test--calls)))))

(ert-deftest warashi-chelly-pr-review-test-gh-failure-creates-nothing ()
  (warashi-chelly-pr-review-test--with-sources
      (lambda (&rest _) (user-error "gh failed"))
    (should-error (warashi-chelly-pr-review-create "/home/user/repo/" 12)
                  :type 'user-error)
    (should-not (assq 'chelly-create warashi-chelly-pr-review-test--calls))))

(ert-deftest warashi-chelly-pr-review-test-refuses-before-fetch ()
  (dolist (case '((nil . nil)
                  (t . (("pr-12" . "/var/lib/chelly/github.com/o/r/pr-12/")))))
    (let ((warashi-chelly-pr-review-test--available (car case))
          (warashi-chelly-pr-review-test--clones (cdr case)))
      (warashi-chelly-pr-review-test--with-sources #'warashi-chelly-pr-review-test--gh-view
        (should-error (warashi-chelly-pr-review-create "/home/user/repo/" 12)
                      :type 'user-error)
        (should-not warashi-chelly-pr-review-test--calls)))))

(ert-deftest warashi-chelly-pr-review-test-gh-ignores-stderr-on-success ()
  "gh の警告で JSON の解析が落ちないよう、成功時の stderr は出力に混ぜない。"
  (let ((warashi-chelly-pr-review-gh-program "sh"))
    (should (equal "[]"
                   (string-trim
                    (warashi-chelly-pr-review--gh temporary-file-directory
                                                  "-c" "echo notice >&2; echo '[]'"))))))

(ert-deftest warashi-chelly-pr-review-test-gh-reports-output-on-failure ()
  (let ((warashi-chelly-pr-review-gh-program "sh")
        (default-directory temporary-file-directory))
    (let ((err (should-error
                (warashi-chelly-pr-review--gh temporary-file-directory
                                              "-c" "echo no default repo >&2; exit 1")
                :type 'user-error)))
      (should (string-match-p "no default repo" (cadr err))))
    (should (equal "ok"
                   (string-trim
                    (warashi-chelly-pr-review--gh temporary-file-directory
                                                  "-c" "echo ok"))))))

(ert-deftest warashi-chelly-pr-review-test-install ()
  (warashi-chelly-pr-review-install)
  (should (eq 'warashi-chelly-pr-review
              (plist-get (cdr (transient-get-suffix 'warashi-chelly-handoff "p"))
                         :command))))

(provide 'warashi-chelly-pr-review-test)
;;; warashi-chelly-pr-review-test.el ends here
