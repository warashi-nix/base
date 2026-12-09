;;; warashi-fish-completion-test.el --- fish-completion の補正のテスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'seq)
(require 'warashi-fish-completion)

(defun warashi-fish-completion-test--live-processes ()
  "生きている `warashi-fish-completion--call' 由来のプロセス。"
  (seq-filter (lambda (process)
                (and (process-live-p process)
                     (string-prefix-p "warashi-fish-completion"
                                      (process-name process))))
              (process-list)))

(ert-deftest warashi-fish-completion-test-call-returns-stdout ()
  (should (equal "out\n"
                 (warashi-fish-completion--call
                  "sh" "-c" "echo out; echo err >&2"))))

(ert-deftest warashi-fish-completion-test-call-is-interruptible ()
  (let ((start (float-time)))
    (should (eq 'interrupted
                (with-timeout (0.2 'interrupted)
                  (warashi-fish-completion--call "sleep" "5"))))
    (should (< (- (float-time) start) 2)))
  (should-not (warashi-fish-completion-test--live-processes)))

(ert-deftest warashi-fish-completion-test-call-with-quit-inhibited-does-not-warn ()
  (with-current-buffer (messages-buffer)
    (let ((start (point-max)))
      (should (equal "out\n"
                     (let ((inhibit-quit t))
                       (warashi-fish-completion--call "echo" "out"))))
      (should-not (string-match-p
                   "Blocking call to accept-process-output"
                   (buffer-substring start (point-max)))))))

(ert-deftest warashi-fish-completion-test-call-with-quit-inhibited-is-quittable ()
  (let ((start (float-time)))
    ;; 抜けた後の quit は抑止が解けた直後の関数呼び出しで呼び出し元に
    ;; 伝わるので、ここで受け止める。
    (condition-case nil
        (progn
          (let ((inhibit-quit t))
            (setq quit-flag t)
            (warashi-fish-completion--call "sleep" "5"))
          (ignore))
      (quit nil))
    (should (< (- (float-time) start) 2)))
  (should-not (warashi-fish-completion-test--live-processes)))

(defvar warashi-fish-completion-test--asked nil
  "stub した fish に聞いたプロンプト。新しい順。")

(defun warashi-fish-completion-test--ask (directory prompt)
  "DIRECTORY で PROMPT の候補を求める。fish は聞かれたプロンプトを返す。"
  (let ((default-directory directory))
    (warashi-fish-completion--list-completions-with-desc
     (lambda (raw-prompt)
       (push raw-prompt warashi-fish-completion-test--asked)
       (concat raw-prompt "\n"))
     prompt)))

(defmacro warashi-fish-completion-test--with-fresh-cache (&rest body)
  "何も覚えていない状態から BODY を実行する。"
  (declare (indent 0))
  `(let ((warashi-fish-completion-test--asked nil))
     (warashi-fish-completion-clear-cache)
     (unwind-protect (progn ,@body)
       (warashi-fish-completion-clear-cache))))

(ert-deftest warashi-fish-completion-test-reuses-while-token-grows ()
  (warashi-fish-completion-test--with-fresh-cache
    (should (equal "git ch\n" (warashi-fish-completion-test--ask "/repo/" "git ch")))
    (should (equal "git ch\n" (warashi-fish-completion-test--ask "/repo/" "git che")))
    (should (equal "git ch\n" (warashi-fish-completion-test--ask "/repo/" "git checkout")))
    (should (equal "git ch\n" (warashi-fish-completion-test--ask "/repo/" "git checkout")))
    (should (equal '("git ch") warashi-fish-completion-test--asked))))

(ert-deftest warashi-fish-completion-test-asks-again-when-token-changes ()
  (warashi-fish-completion-test--with-fresh-cache
    (warashi-fish-completion-test--ask "/repo/" "git ch")
    (warashi-fish-completion-test--ask "/repo/" "git checkout ma")
    (warashi-fish-completion-test--ask "/repo/" "git checkout m")
    (warashi-fish-completion-test--ask "/other/" "git checkout ma")
    (should (equal '("git checkout ma" "git checkout m" "git checkout ma" "git ch")
                   warashi-fish-completion-test--asked))))

(ert-deftest warashi-fish-completion-test-asks-again-after-empty-token ()
  (warashi-fish-completion-test--with-fresh-cache
    (warashi-fish-completion-test--ask "/repo/" "ls ")
    (warashi-fish-completion-test--ask "/repo/" "ls --co")
    (should (equal '("ls --co" "ls ") warashi-fish-completion-test--asked))))

(ert-deftest warashi-fish-completion-test-asks-again-after-clear ()
  (warashi-fish-completion-test--with-fresh-cache
    (warashi-fish-completion-test--ask "/repo/" "git ch")
    (warashi-fish-completion-clear-cache)
    (warashi-fish-completion-test--ask "/repo/" "git ch")
    (should (equal '("git ch" "git ch") warashi-fish-completion-test--asked))))

(provide 'warashi-fish-completion-test)
;;; warashi-fish-completion-test.el ends here
