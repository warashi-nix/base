;;; warashi-chelly-handoff-test.el --- Magit からの chelly-handoff のテスト  -*- lexical-binding: t; -*-

;;; Commentary:

;; テストの sandbox には git が無いので、git の出力は固定の行で与え、
;; chelly-handoff の起動は `magit-start-process' を差し替えて記録する。

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'warashi-chelly-handoff)

(defconst warashi-chelly-handoff-test--repository "/home/user/ghq/github.com/example/repo/"
  "repository の toplevel。")

(defconst warashi-chelly-handoff-test--hex-id
  "x-e383ade382b0e382a4e383b320e4bfaee6ada3"
  "\"ログイン 修正\" の ID。chelly-handoff が path に使えない名前に付ける。")

(defconst warashi-chelly-handoff-test--config
  `("remote.handoff-repo.chelly-base 1111111111111111111111111111111111111111"
    "remote.handoff-v1.2.chelly-base 2222222222222222222222222222222222222222"
    ,(format "remote.handoff-%s.chelly-base 3333333333333333333333333333333333333333"
             warashi-chelly-handoff-test--hex-id))
  "`git config --get-regexp' が返す chelly-base の行。")

(defvar warashi-chelly-handoff-test--started nil
  "差し替えた `magit-start-process' の呼び出し。(default-directory program . args) を積む。")

(defmacro warashi-chelly-handoff-test--with-repository (config &rest body)
  "chelly-base の行が CONFIG の repository で BODY を実行する。
chelly-handoff の起動は `warashi-chelly-handoff-test--started' に積むだけにする。"
  (declare (indent 1))
  `(let ((warashi-chelly-handoff-test--started nil)
         (default-directory warashi-chelly-handoff-test--repository))
     (cl-letf (((symbol-function 'warashi-chelly-workspace-available-p) (lambda () t))
               ((symbol-function 'magit-toplevel)
                (lambda (&rest _) warashi-chelly-handoff-test--repository))
               ((symbol-function 'magit-git-lines)
                (lambda (&rest args)
                  (if (equal (car args) "config") ,config
                    (ert-fail (format "unexpected git %S" args)))))
               ((symbol-function 'magit-start-process)
                (lambda (program _input &rest args)
                  (push (cons default-directory (cons program args))
                        warashi-chelly-handoff-test--started)
                  nil)))
       ,@body)))

(ert-deftest warashi-chelly-handoff-test-names-from-config ()
  (should (equal `(("repo" . "repo")
                   ("v1.2" . "v1.2")
                   ("ログイン 修正" . ,warashi-chelly-handoff-test--hex-id))
                 (warashi-chelly-handoff--parse-names warashi-chelly-handoff-test--config)))
  (should-not (warashi-chelly-handoff--parse-names nil)))

(ert-deftest warashi-chelly-handoff-test-read-name-single ()
  (warashi-chelly-handoff-test--with-repository
      (list (car warashi-chelly-handoff-test--config))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _) (ert-fail "prompted"))))
      (should (equal "repo" (warashi-chelly-handoff--read-name "Fetch"))))))

(ert-deftest warashi-chelly-handoff-test-read-name-multiple ()
  (warashi-chelly-handoff-test--with-repository warashi-chelly-handoff-test--config
    (cl-letf (((symbol-function 'completing-read)
               (lambda (_prompt collection &optional _predicate require-match &rest _)
                 (should (equal '("repo" "v1.2" "ログイン 修正")
                                (all-completions "" collection)))
                 (should require-match)
                 "v1.2")))
      (should (equal "v1.2" (warashi-chelly-handoff--read-name "Fetch"))))))

(ert-deftest warashi-chelly-handoff-test-read-name-none ()
  (warashi-chelly-handoff-test--with-repository nil
    (should-error (warashi-chelly-handoff--read-name "Fetch") :type 'user-error)))

(ert-deftest warashi-chelly-handoff-test-fetch-and-update-run-in-toplevel ()
  (warashi-chelly-handoff-test--with-repository warashi-chelly-handoff-test--config
    (let ((default-directory (concat warashi-chelly-handoff-test--repository "notes/")))
      (warashi-chelly-handoff-fetch "ログイン 修正")
      (warashi-chelly-handoff-update "v1.2"))
    (should (equal `((,warashi-chelly-handoff-test--repository "chelly-handoff" "update" "v1.2")
                     (,warashi-chelly-handoff-test--repository "chelly-handoff" "fetch" "ログイン 修正"))
                   warashi-chelly-handoff-test--started))))

(ert-deftest warashi-chelly-handoff-test-send-runs-in-toplevel ()
  (warashi-chelly-handoff-test--with-repository warashi-chelly-handoff-test--config
    (warashi-chelly-handoff-send "repo" '("main" "origin/main"))
    (warashi-chelly-handoff-send "v1.2" nil)
    (should (equal `((,warashi-chelly-handoff-test--repository "chelly-handoff" "send" "v1.2")
                     (,warashi-chelly-handoff-test--repository "chelly-handoff" "send" "repo" "main" "origin/main"))
                   warashi-chelly-handoff-test--started))))

(ert-deftest warashi-chelly-handoff-test-fetch-opens-log-of-the-id-remote ()
  (let (after-fetch)
    (warashi-chelly-handoff-test--with-repository warashi-chelly-handoff-test--config
      (cl-letf (((symbol-function 'warashi-chelly-handoff--start)
                 (lambda (_args after) (funcall after 0)))
                ((symbol-function 'warashi-chelly-handoff--after-fetch)
                 (lambda (id status) (setq after-fetch (list id status)))))
        (warashi-chelly-handoff-fetch "ログイン 修正")))
    (should (equal (list warashi-chelly-handoff-test--hex-id 0) after-fetch))))

(ert-deftest warashi-chelly-handoff-test-refuses-without-handoff ()
  (warashi-chelly-handoff-test--with-repository warashi-chelly-handoff-test--config
    (cl-letf (((symbol-function 'warashi-chelly-workspace-available-p) (lambda () nil)))
      (should-error (warashi-chelly-handoff-fetch "repo") :type 'user-error))
    (let ((default-directory "/ssh:remote:/home/user/repo/"))
      (should-error (warashi-chelly-handoff-update "repo") :type 'user-error))
    (cl-letf (((symbol-function 'magit-toplevel) (lambda (&rest _) nil)))
      (should-error (warashi-chelly-handoff-create "repo") :type 'user-error))
    (should-not warashi-chelly-handoff-test--started)))

(ert-deftest warashi-chelly-handoff-test-create ()
  (warashi-chelly-handoff-test--with-repository nil
    (cl-letf (((symbol-function 'warashi-git-wit-memo) (lambda (_) nil))
              ((symbol-function 'magit-get-current-branch) (lambda () "feature-x"))
              ((symbol-function 'read-string)
               (lambda (_prompt _initial _history default &rest _)
                 (should (equal "feature-x" default))
                 default)))
      (call-interactively #'warashi-chelly-handoff-create))
    (should (equal `((,warashi-chelly-handoff-test--repository "chelly-handoff" "create" "feature-x"))
                   warashi-chelly-handoff-test--started))))

(ert-deftest warashi-chelly-handoff-test-create-defaults-to-wit-memo ()
  (warashi-chelly-handoff-test--with-repository nil
    (cl-letf (((symbol-function 'warashi-git-wit-memo)
               (lambda (directory)
                 (should (equal warashi-chelly-handoff-test--repository directory))
                 "ログイン 修正"))
              ((symbol-function 'magit-get-current-branch) (lambda () "feature-x"))
              ((symbol-function 'read-string)
               (lambda (_prompt _initial _history default &rest _)
                 (should (equal "ログイン 修正" default))
                 default)))
      (call-interactively #'warashi-chelly-handoff-create))
    (should (equal `((,warashi-chelly-handoff-test--repository "chelly-handoff" "create" "ログイン 修正"))
                   warashi-chelly-handoff-test--started))))

(ert-deftest warashi-chelly-handoff-test-create-rejects-empty-name ()
  (warashi-chelly-handoff-test--with-repository nil
    (should-error (warashi-chelly-handoff-create "") :type 'user-error)
    (should-not warashi-chelly-handoff-test--started)))

(ert-deftest warashi-chelly-handoff-test-remove ()
  (warashi-chelly-handoff-test--with-repository warashi-chelly-handoff-test--config
    (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
      (warashi-chelly-handoff-remove "repo" nil)
      (warashi-chelly-handoff-remove "v1.2" '("--force")))
    (should (equal `((,warashi-chelly-handoff-test--repository "chelly-handoff" "remove" "v1.2" "--force")
                     (,warashi-chelly-handoff-test--repository "chelly-handoff" "remove" "repo"))
                   warashi-chelly-handoff-test--started))))

(ert-deftest warashi-chelly-handoff-test-remove-declined ()
  (warashi-chelly-handoff-test--with-repository warashi-chelly-handoff-test--config
    (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) nil)))
      (should-error (warashi-chelly-handoff-remove "repo" nil) :type 'user-error))
    (should-not warashi-chelly-handoff-test--started)))

(ert-deftest warashi-chelly-handoff-test-log-range ()
  (should (equal "1111111..handoff-repo/feat"
                 (warashi-chelly-handoff--log-range "1111111" '("handoff-repo/feat"))))
  (should-not (warashi-chelly-handoff--log-range "1111111" nil))
  (should-not (warashi-chelly-handoff--log-range nil '("handoff-repo/feat")))
  (should-not (warashi-chelly-handoff--log-range
               "1111111" '("handoff-repo/feat" "handoff-repo/main"))))

(defmacro warashi-chelly-handoff-test--after-fetch (status &rest body)
  "fetch が STATUS で終わった後の処理を走らせて BODY を実行する。
BODY では開いた log を `logged' で、process buffer の表示を `process-shown' で見る。"
  (declare (indent 1))
  `(let ((logged nil)
         (process-shown nil)
         (default-directory warashi-chelly-handoff-test--repository))
     (cl-letf (((symbol-function 'magit-get)
                (lambda (&rest keys)
                  ;; agent が send の先端に rebase していると、範囲の起点は base ではない。
                  (should (equal '("remote" "handoff-repo" "chelly-fetched-base") keys))
                  "1111111"))
               ((symbol-function 'magit-git-lines)
                (lambda (&rest args)
                  (should (equal "for-each-ref" (car args)))
                  (should (equal "refs/remotes/handoff-repo/" (car (last args))))
                  '("handoff-repo/feat")))
               ((symbol-function 'magit-log-arguments) (lambda (&rest _) '(("-n256") nil)))
               ((symbol-function 'magit-log-setup-buffer)
                (lambda (revs args files) (setq logged (list revs args files))))
               ((symbol-function 'magit-process-buffer)
                (lambda (&rest _) (setq process-shown t))))
       (warashi-chelly-handoff--after-fetch "repo" ,status)
       ,@body)))

(ert-deftest warashi-chelly-handoff-test-after-fetch-opens-log ()
  (warashi-chelly-handoff-test--after-fetch 0
    (should (equal '(("1111111..handoff-repo/feat") ("-n256") nil) logged))
    (should-not process-shown)))

(ert-deftest warashi-chelly-handoff-test-after-fetch-shows-findings ()
  (warashi-chelly-handoff-test--after-fetch 1
    (should (equal '(("1111111..handoff-repo/feat") ("-n256") nil) logged))
    (should process-shown)))

(ert-deftest warashi-chelly-handoff-test-after-fetch-failure ()
  (warashi-chelly-handoff-test--after-fetch 2
    (should-not logged)))

(ert-deftest warashi-chelly-handoff-test-install ()
  (warashi-chelly-handoff-install)
  (should (eq 'warashi-chelly-handoff (keymap-lookup magit-mode-map "@")))
  (should (eq 'warashi-chelly-handoff
              (plist-get (cdr (transient-get-suffix 'magit-dispatch "@")) :command))))

(provide 'warashi-chelly-handoff-test)
;;; warashi-chelly-handoff-test.el ends here
