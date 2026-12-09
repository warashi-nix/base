;;; warashi-chelly-prepare.el --- 承認待ちで止まった chelly の session を承認して起動し直す  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Shinnosuke Sawada-Dazai

;; Version: 0.1.0
;; Package-Requires: ((emacs "31.1") (agentel "0.1.0"))
;; Keywords: convenience, tools

;;; Code:

(require 'subr-x)
(require 'agentel)

(defgroup warashi-chelly-prepare nil
  "Approve the dependency files chelly stopped at."
  :group 'tools
  :prefix "warashi-chelly-prepare-")

(defcustom warashi-chelly-prepare-program "chelly"
  "Program that approves dependency files."
  :type 'string)

(defun warashi-chelly-prepare--pending (lines)
  "Return the (PROJECT . HASH) pairs waiting for approval in stderr LINES."
  (let (project pending)
    (dolist (line lines)
      (cond
       ((string-match "\\`chelly: dependency files of \\(.+\\) are not approved" line)
        (setq project (match-string 1 line)))
       ((and project
             (string-match "\\`[ \t]*chelly prepare approve \\([0-9a-f]\\{64\\}\\)\\'" line))
        (push (cons project (match-string 1 line)) pending)
        (setq project nil))))
    (nreverse pending)))

(defun warashi-chelly-prepare--approve (hash)
  "Approve the dependency files of HASH, or signal an error with chelly's output."
  (with-temp-buffer
    ;; session の cwd が TRAMP でも、chelly は手元で動かす。
    (let* ((default-directory temporary-file-directory)
           (status (call-process warashi-chelly-prepare-program nil t nil
                                 "prepare" "approve" hash)))
      (unless (eql status 0)
        (error "Approving %s failed: %s" hash (string-trim (buffer-string)))))))

;;;###autoload
(defun warashi-chelly-prepare-approve ()
  "Approve the dependency files the current session stopped at, and restart it."
  (interactive)
  (let* ((session (or (agentel-session-current)
                      (user-error "Not in an agentel session")))
         (entry (agentel-conversation-find session 'stderr))
         (pending (and entry (agentel-store-get entry 'failed)
                       (warashi-chelly-prepare--pending
                        (agentel-store-get entry 'lines)))))
    (unless pending
      (user-error "This session did not stop for dependency files to approve"))
    (when (yes-or-no-p (format "Approve dependency files of %s and restart? "
                               (mapconcat #'car pending ", ")))
      (dolist (item pending)
        (warashi-chelly-prepare--approve (cdr item)))
      (agentel-replace session))))

(provide 'warashi-chelly-prepare)
;;; warashi-chelly-prepare.el ends here
