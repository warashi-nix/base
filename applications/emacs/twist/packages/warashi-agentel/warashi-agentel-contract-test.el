;;; warashi-agentel-contract-test.el --- agentel との契約テスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'agentel)

(ert-deftest warashi-agentel-contract-test-start-with-prefix-without-display ()
  (let* ((received nil)
         ;; 本物の agent の代わりに、応答せず request を読み捨て続ける process を
         ;; 置く。すぐ終わる process だと、request を書く前に pipe が閉じて
         ;; `agentel-start' が失敗することがある。後ろに付く agent の program
         ;; は sh の位置引数として捨てる。
         (agentel-command-prefix
          (lambda (options)
            (setq received (plist-get options :cwd))
            '("sh" "-c" "exec cat >/dev/null" "sh")))
         (cwd (file-name-as-directory temporary-file-directory))
         (session nil))
    (unwind-protect
        (progn
          (setq session (agentel-start :cwd cwd :display nil))
          (should (equal cwd received))
          (should (buffer-live-p (agentel-session-buffer session)))
          (should-not (get-buffer-window (agentel-session-buffer session) t)))
      (when session
        (kill-buffer (agentel-session-buffer session))))))

(ert-deftest warashi-agentel-contract-test-clear-keeps-start-options ()
  (let* ((received nil)
         (agentel-command-prefix
          (lambda (options)
            (push options received)
            '("sh" "-c" "exec cat >/dev/null" "sh")))
         (cwd (file-name-as-directory temporary-file-directory))
         (session nil)
         (cleared nil))
    (unwind-protect
        (progn
          (setq session (agentel-start :cwd cwd :display nil
                                       :handoff "fix" :project "fix (handoff)"))
          (setq cleared (agentel-clear session ""))
          (should (= 2 (length received)))
          (dolist (options received)
            (should (equal "fix" (plist-get options :handoff)))
            (should (equal "fix (handoff)" (plist-get options :project))))
          (should (equal "fix (handoff)" (agentel-session-project-name cleared))))
      (dolist (s (list session cleared))
        (when (and s (buffer-live-p (agentel-session-buffer s)))
          (kill-buffer (agentel-session-buffer s)))))))

(provide 'warashi-agentel-contract-test)
;;; warashi-agentel-contract-test.el ends here
