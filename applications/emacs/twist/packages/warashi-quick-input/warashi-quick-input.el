;;; warashi-quick-input.el --- 他のアプリへ渡す文章を書くための一時バッファ  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Shinnosuke Sawada-Dazai

;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: convenience, i18n

;;; Commentary:

;; クリップボードへ入れるのを Emacs ではなくスクリプトにするのは、daemon が
;; 最後のフレームを閉じると display との接続ごと選択の所有権を失うため。

;;; Code:

(require 'server)

(defun warashi-quick-input-finish ()
  "書いた内容を保存して emacsclient に返す。"
  (interactive)
  (save-buffer)
  (server-edit))

(defun warashi-quick-input-abort ()
  "内容を捨て、ファイルを消して emacsclient に返す。
空にするのではなく消すのは、呼び出し側が空のまま確定したのと見分けられるようにするため。"
  (interactive)
  (set-buffer-modified-p nil)
  (delete-file buffer-file-name)
  (server-edit))

(defvar-keymap warashi-quick-input-mode-map
  "C-c C-c" #'warashi-quick-input-finish
  "C-c C-k" #'warashi-quick-input-abort)

;;;###autoload
(define-derived-mode warashi-quick-input-mode text-mode "Quick-Input"
  "他のアプリへ渡す文章を書くためのモード。"
  ;; 末尾に改行を足すと、貼り付け先で余計な改行になる。
  (setq-local require-final-newline nil)
  (when default-input-method
    (activate-input-method default-input-method)))

;;;###autoload
(add-to-list 'auto-mode-alist '("\\.quick-input\\'" . warashi-quick-input-mode))

(provide 'warashi-quick-input)
;;; warashi-quick-input.el ends here
