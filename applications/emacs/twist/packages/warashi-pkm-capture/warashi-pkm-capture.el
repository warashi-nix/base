;;; warashi-pkm-capture.el --- モバイル capture を inbox.org へ取り込む  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Shinnosuke Sawada-Dazai

;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: outlines, convenience

;;; Code:

;; url-request-* を let で効かせるにも、応答のバッファローカル変数を読むにも
;; url-http がロード済みである必要がある。
(require 'url-http)
(require 'iso8601)
(require 'org-id)

(defvar url-http-response-status)
(defvar url-http-end-of-headers)

(defcustom warashi-pkm-capture-endpoint-file
  (file-name-concat (or (getenv "XDG_CONFIG_HOME") "~/.config")
                    "mobile-capture/endpoint")
  "モバイル capture の queue を提供する webhook のベース URL を収めたファイル。"
  :type 'file
  :group 'org)

(defcustom warashi-pkm-capture-token-file
  (file-name-concat (or (getenv "XDG_CONFIG_HOME") "~/.config")
                    "mobile-capture/consumer-token")
  "consumer 用の Authorization ヘッダー値を収めたファイル。"
  :type 'file
  :group 'org)

(defun warashi-pkm-capture--read-file (file)
  "FILE の中身を前後の空白を除いて返す。"
  (with-temp-buffer
    (insert-file-contents file)
    (string-trim (buffer-string))))

(defcustom warashi-pkm-capture-inbox-file nil
  "取り込み先の inbox.org。"
  :type '(choice (const nil) file)
  :group 'org)

(defcustom warashi-pkm-capture-orglint-command nil
  "取り込んだ内容に orglint をかけるコマンドと引数。"
  :type '(repeat string)
  :group 'org)

(defvar warashi-pkm-capture--unacked nil
  "ack しそこねた capture の id。次の同期の先頭で送り直す。")

(defun warashi-pkm-capture--request (method path &optional payload)
  "queue の PATH へ METHOD で要求を出し、応答の JSON を alist で返す。
PAYLOAD が非 nil ならそれを JSON の body として送る。"
  (let* ((url-request-method method)
         (url-request-data
          (when payload (encode-coding-string (json-serialize payload) 'utf-8)))
         (url-request-extra-headers
          (append `(("Authorization"
                     . ,(warashi-pkm-capture--read-file warashi-pkm-capture-token-file)))
                  (when payload '(("Content-Type" . "application/json")))))
         (buffer (url-retrieve-synchronously
                  (concat (warashi-pkm-capture--read-file warashi-pkm-capture-endpoint-file)
                          path)
                  t t 30)))
    (unless buffer
      (error "capture の queue への %s %s に失敗しました" method path))
    (unwind-protect
        (with-current-buffer buffer
          ;; ヘッダーは自分で探さない。Emacs 29 以降の url-http は CRLF を
          ;; 落とさなくなったため、"\n\n" を探す実装は本文に辿り着けない。
          (unless (and (<= 200 url-http-response-status)
                       (< url-http-response-status 300))
            (error "capture の queue が %d を返しました (%s %s)"
                   url-http-response-status method path))
          (goto-char url-http-end-of-headers)
          (decode-coding-region (point) (point-max) 'utf-8)
          (json-parse-buffer :object-type 'alist :array-type 'list))
      (kill-buffer buffer))))

(defun warashi-pkm-capture--to-org (capture &optional id)
  "CAPTURE を inbox.org のエントリ 1 件分の文字列にする。
CAPTURE は text と createdAt を持つ alist。
ID を省略した場合は `org-id-new' で採番する。"
  (let* ((lines (split-string (string-trim (alist-get 'text capture)) "\n"))
         (body (string-trim-right (string-join (cdr lines) "\n"))))
    (concat "* " (car lines) "\n"
            ":PROPERTIES:\n"
            ":ID: " (or id (org-id-new)) "\n"
            ":CAPTURED: "
            (format-time-string
             (org-time-stamp-format t t)
             (encode-time (iso8601-parse (alist-get 'createdAt capture))))
            "\n"
            ":END:\n"
            (if (string-empty-p body) "" (concat body "\n")))))

(defun warashi-pkm-capture--ack ()
  "`warashi-pkm-capture--unacked' の id を queue から消す。"
  (when warashi-pkm-capture--unacked
    (warashi-pkm-capture--request
     "POST" "/ack" `((ids . ,(vconcat warashi-pkm-capture--unacked))))
    (setq warashi-pkm-capture--unacked nil)))

(defun warashi-pkm-capture-sync ()
  "queue にあるモバイル capture を inbox.org へ取り込む。"
  (interactive)
  (warashi-pkm-capture--ack)
  (let ((captures
         (alist-get 'items (warashi-pkm-capture--request "GET" "/pending"))))
    (if (null captures)
        (message "取り込む capture はありません")
      (find-file warashi-pkm-capture-inbox-file)
      (goto-char (point-max))
      (unless (bolp) (insert "\n"))
      (let ((start (point))
            (lint (get-buffer-create "*pkm-orglint*")))
        (dolist (capture captures)
          (insert (warashi-pkm-capture--to-org capture)))
        (save-buffer)
        (with-current-buffer lint (erase-buffer))
        ;; orglint は -fix で直せる分を書き戻してから検査する。直らなかった分は
        ;; 巻き戻さずに残す。巻き戻すと queue から取り直しても同じ場所で落ち、
        ;; 手で直す経路が無くなるため。
        (let ((linted (eq 0 (apply #'call-process
                                   (car warashi-pkm-capture-orglint-command)
                                   nil lint nil
                                   (cdr warashi-pkm-capture-orglint-command)))))
          (revert-buffer t t)
          (goto-char (min start (point-max)))
          (setq warashi-pkm-capture--unacked
                (mapcar (lambda (capture) (alist-get 'id capture)) captures))
          (warashi-pkm-capture--ack)
          (if linted
              (message "%d 件取り込みました" (length captures))
            (display-buffer lint)
            (message "%d 件取り込みましたが orglint が通っていません"
                     (length captures))))))))

(provide 'warashi-pkm-capture)
;;; warashi-pkm-capture.el ends here
