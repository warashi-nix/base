;;; warashi-chelly-prepare-contract-test.el --- agentel との契約テスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'agentel)
(require 'warashi-chelly-prepare)

(defconst warashi-chelly-prepare-contract-test--hash (make-string 64 ?a))

(defun warashi-chelly-prepare-contract-test--wait (predicate)
  "PREDICATE が non-nil を返すまで、5 秒を限りに process の出力を待つ。"
  (let ((deadline (+ (float-time) 5)))
    (while (and (not (funcall predicate)) (< (float-time) deadline))
      (accept-process-output nil 0.05))
    (funcall predicate)))

(ert-deftest warashi-chelly-prepare-contract-test-failed-start-keeps-stderr ()
  (let* ((starts 0)
         (agentel-command-prefix
          (lambda (_options)
            (cl-incf starts)
            (list "sh" "-c"
                  ;; pipe の一度の読み出しを超える差分の後でも行が割れない。
                  (concat "i=0; while [ $i -lt 3000 ]; do printf '+%0100d\\n' $i; i=$((i+1)); done >&2\n"
                          "echo 'chelly: dependency files of github.com/o/r are not approved; after review run:' >&2\n"
                          "echo '  chelly prepare approve " warashi-chelly-prepare-contract-test--hash "' >&2\n"
                          "exit 1")
                  "sh")))
         (cwd (file-name-as-directory temporary-file-directory))
         (session nil)
         (replaced nil))
    (unwind-protect
        (progn
          (setq session (agentel-start :cwd cwd :display nil))
          (should (warashi-chelly-prepare-contract-test--wait
                   (lambda ()
                     (when-let* ((entry (agentel-conversation-find session 'stderr)))
                       (agentel-store-get entry 'failed)))))
          (with-current-buffer (agentel-session-buffer session)
            (should (eq session (agentel-session-current))))
          (should (equal `(("github.com/o/r" . ,warashi-chelly-prepare-contract-test--hash))
                         (warashi-chelly-prepare--pending
                          (agentel-store-get (agentel-conversation-find session 'stderr)
                                             'lines))))
          (should (equal 3002 (length (agentel-store-get
                                       (agentel-conversation-find session 'stderr)
                                       'lines))))
          (setq replaced (agentel-replace session))
          (should (= 2 starts))
          (should (equal cwd (agentel-session-cwd replaced))))
      (dolist (s (list session replaced))
        (when (and s (buffer-live-p (agentel-session-buffer s)))
          (kill-buffer (agentel-session-buffer s)))))))

(provide 'warashi-chelly-prepare-contract-test)
;;; warashi-chelly-prepare-contract-test.el ends here
