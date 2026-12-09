;;; warashi-chelly-prepare-test.el --- 依存の承認と起動し直しのテスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'warashi-chelly-prepare)

(defconst warashi-chelly-prepare-test--hash-a (make-string 64 ?a))
(defconst warashi-chelly-prepare-test--hash-b (make-string 64 ?b))

(defun warashi-chelly-prepare-test--lines ()
  "2 つの project が承認待ちで止まったときの stderr。"
  (list "--- /dev/null"
        "+++ github.com/o/r/flake.lock"
        "chelly: dependency files of github.com/o/r are not approved; after review run:"
        (concat "chelly prepare approve " warashi-chelly-prepare-test--hash-a)
        "chelly: dependency files of github.com/example/repo are not approved; after review run:"
        (concat "chelly prepare approve " warashi-chelly-prepare-test--hash-b)))

(defmacro warashi-chelly-prepare-test--with-session (lines failed answer exit &rest body)
  "stderr が LINES、失敗が FAILED の session で BODY を実行する。
`yes-or-no-p' は ANSWER を返し、偽の chelly は EXIT で終わる。BODY では
`bin' が偽の chelly の置き場所、`replaced' が `agentel-replace' の引数。"
  (declare (indent 4))
  `(let* ((bin (make-temp-file "warashi-chelly-prepare-test" t))
          (log (expand-file-name "calls" bin))
          (exec-path (cons bin exec-path))
          (replaced nil))
     (with-temp-file (expand-file-name "chelly" bin)
       (insert "#!/bin/sh\necho \"$@\" >>" log "\necho 'chelly: refused' >&2\nexit "
               (number-to-string ,exit) "\n"))
     (set-file-modes (expand-file-name "chelly" bin) #o755)
     (unwind-protect
         (cl-letf (((symbol-function 'agentel-session-current) (lambda () 'session))
                   ((symbol-function 'agentel-conversation-find)
                    (lambda (session key)
                      (should (eq 'session session))
                      (should (eq 'stderr key))
                      'entry))
                   ((symbol-function 'agentel-store-get)
                    (lambda (entry key)
                      (should (eq 'entry entry))
                      (pcase key ('lines ,lines) ('failed ,failed))))
                   ((symbol-function 'yes-or-no-p) (lambda (_prompt) ,answer))
                   ((symbol-function 'agentel-replace)
                    (lambda (&rest args) (setq replaced args))))
           ,@body)
       (delete-directory bin t))))

(defun warashi-chelly-prepare-test--calls (bin)
  "BIN の偽の chelly が受けた引数の行。"
  (let ((log (expand-file-name "calls" bin)))
    (when (file-exists-p log)
      (with-temp-buffer
        (insert-file-contents log)
        (split-string (buffer-string) "\n" t)))))

(ert-deftest warashi-chelly-prepare-test-approves-all-and-restarts ()
  (warashi-chelly-prepare-test--with-session (warashi-chelly-prepare-test--lines) t t 0
    (warashi-chelly-prepare-approve)
    (should (equal (list (concat "prepare approve " warashi-chelly-prepare-test--hash-a)
                         (concat "prepare approve " warashi-chelly-prepare-test--hash-b))
                   (warashi-chelly-prepare-test--calls bin)))
    (should (equal '(session) replaced))))

(ert-deftest warashi-chelly-prepare-test-asks-with-projects ()
  (let ((prompt nil))
    (warashi-chelly-prepare-test--with-session (warashi-chelly-prepare-test--lines) t nil 0
      (cl-letf (((symbol-function 'yes-or-no-p)
                 (lambda (p) (setq prompt p) nil)))
        (warashi-chelly-prepare-approve))
      (should (string-match-p "github.com/o/r" prompt))
      (should (string-match-p "github.com/example/repo" prompt)))))

(ert-deftest warashi-chelly-prepare-test-declined-does-nothing ()
  (warashi-chelly-prepare-test--with-session (warashi-chelly-prepare-test--lines) t nil 0
    (warashi-chelly-prepare-approve)
    (should-not (warashi-chelly-prepare-test--calls bin))
    (should-not replaced)))

(ert-deftest warashi-chelly-prepare-test-failed-approve-stops ()
  (warashi-chelly-prepare-test--with-session (warashi-chelly-prepare-test--lines) t t 1
    (let ((err (should-error (warashi-chelly-prepare-approve))))
      (should (string-match-p "chelly: refused" (error-message-string err))))
    (should (= 1 (length (warashi-chelly-prepare-test--calls bin))))
    (should-not replaced)))

(ert-deftest warashi-chelly-prepare-test-refuses-running-session ()
  (warashi-chelly-prepare-test--with-session (warashi-chelly-prepare-test--lines) nil t 0
    (should-error (warashi-chelly-prepare-approve) :type 'user-error)
    (should-not (warashi-chelly-prepare-test--calls bin))))

(ert-deftest warashi-chelly-prepare-test-refuses-other-failure ()
  (warashi-chelly-prepare-test--with-session '("chelly: preparation for x failed") t t 0
    (should-error (warashi-chelly-prepare-approve) :type 'user-error)
    (should-not (warashi-chelly-prepare-test--calls bin))))

(ert-deftest warashi-chelly-prepare-test-refuses-outside-session ()
  (cl-letf (((symbol-function 'agentel-session-current) (lambda () nil)))
    (should-error (warashi-chelly-prepare-approve) :type 'user-error)))

(provide 'warashi-chelly-prepare-test)
;;; warashi-chelly-prepare-test.el ends here
