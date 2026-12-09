;;; warashi-chelly-workspace.el --- 専用ユーザーの作業領域の場所と命名  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Shinnosuke Sawada-Dazai

;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: convenience, tools

;;; Code:

(require 'hex-util)
(require 'project)
(require 'seq)
(require 'subr-x)

(defgroup warashi-chelly-workspace nil
  "専用ユーザーの作業領域。"
  :group 'tools
  :prefix "warashi-chelly-workspace-")

(defcustom warashi-chelly-workspace-root
  (if (eq system-type 'darwin)
      "~/chelly-workspaces/"
    "/srv/chelly-workspaces/")
  "専用 clone の作業領域。"
  :type 'directory)

(defun warashi-chelly-workspace--root ()
  "symlink を解決した root をディレクトリ形式で返す。"
  (file-name-as-directory (file-truename warashi-chelly-workspace-root)))

(defun warashi-chelly-workspace-name (id)
  "clone のディレクトリ名や remote handoff-ID の ID から handoff 名を返す。"
  ;; 名前から ID への変換は chelly-handoff だけが持ち、ここは戻す向きだけを持つ。
  ;; 両側に変換を置くと、path に使える名前の判定がずれたときに別の clone を指す。
  (if (string-match "\\`x-\\(\\(?:[0-9a-f][0-9a-f]\\)+\\)\\'" id)
      (decode-coding-string (decode-hex-string (match-string 1 id)) 'utf-8)
    id))

(defun warashi-chelly-workspace-parse (directory)
  "ローカルの DIRECTORY が専用 clone そのものなら (PROJECT . NAME) を返す。
PROJECT は ghq の path。.git を持つ最初のディレクトリを clone とみなす。"
  (when-let* (((not (file-remote-p directory)))
              (root (warashi-chelly-workspace--root))
              (directory (file-name-as-directory (file-truename directory)))
              ((string-prefix-p root directory))
              (parts (split-string (string-remove-prefix root directory) "/" t))
              ((<= 2 (length parts)))
              ((file-exists-p (expand-file-name ".git" directory)))
              ((not (seq-some
                     (lambda (depth)
                       (file-exists-p
                        (expand-file-name
                         ".git" (concat root (string-join (seq-take parts depth) "/")))))
                     (number-sequence 1 (1- (length parts)))))))
    (cons (string-join (butlast parts) "/")
          (warashi-chelly-workspace-name (car (last parts))))))

(defun warashi-chelly-workspace-project-name (directory)
  "DIRECTORY が専用 clone なら \"<repo> / <handoff 名> (chelly)\" を返す。
それ以外では nil。"
  (when-let* ((workspace (warashi-chelly-workspace-parse directory)))
    (format "%s / %s (chelly)"
            (file-name-nondirectory (car workspace)) (cdr workspace))))

(defun warashi-chelly-workspace--project-name (orig project)
  "PROJECT が専用 clone なら repo 名付きの名前を返し、それ以外は ORIG に任せる。"
  ;; root の basename、つまり handoff 名だけでは、別 repo の同名 handoff の
  ;; eshell や compile の buffer が同じ名前になって衝突する。
  ;; リモートの root で `file-truename' を呼ぶと接続が起きるので判定に入らない。
  (let ((root (project-root project)))
    (or (and (not (file-remote-p root))
             (warashi-chelly-workspace-project-name root))
        (funcall orig project))))

(defun warashi-chelly-workspace-install-project-name ()
  "専用 clone の `project-name' に repo 名と種類を含める。"
  ;; `.dir-locals.el' の `project-vc-name' にしないのは、clone の作業 tree に
  ;; 置くと handoff のコミットに漏れ、専用ユーザーが名前を書き換えられるため。
  (advice-add 'project-name :around #'warashi-chelly-workspace--project-name))

(defcustom warashi-chelly-workspace-handoff-program "chelly-handoff"
  "chelly-handoff の実行ファイル名かパス。"
  :type 'string)

(defun warashi-chelly-workspace-available-p ()
  "このホストで専用 clone を作れるなら非 nil。"
  ;; chelly-handoff は専用領域の無いホストにも入る。実行ファイルだけで
  ;; 判定すると、そのホストで種類を聞いた末に create が失敗する。
  (and (executable-find warashi-chelly-workspace-handoff-program)
       (file-directory-p warashi-chelly-workspace-root)
       t))

(defun warashi-chelly-workspace--place (repository)
  "本人の REPOSITORY の専用 clone を並べるディレクトリを返す。
専用領域が無いホスト、ghq の外の repository、リモートでは nil。"
  (when (and (not (file-remote-p repository))
             (warashi-chelly-workspace-available-p))
    (with-temp-buffer
      (let ((default-directory (file-name-as-directory repository)))
        (when (eql 0 (call-process warashi-chelly-workspace-handoff-program
                                   nil (list (current-buffer) nil) nil "where"))
          (let ((line (string-trim (buffer-string))))
            (and (file-name-absolute-p line) line)))))))

(defun warashi-chelly-workspace-list (repository)
  "本人の REPOSITORY から作られた専用 clone を (NAME . DIRECTORY) で返す。
専用領域が無いホストでは nil。"
  (let ((parent (warashi-chelly-workspace--place repository)))
    (when (and parent (file-directory-p parent))
      (mapcar (lambda (id)
                (cons (warashi-chelly-workspace-name id)
                      (file-name-as-directory (expand-file-name id parent))))
              (seq-filter (lambda (name)
                            (and (not (string-prefix-p "." name))
                                 (file-directory-p (expand-file-name name parent))))
                          (directory-files parent))))))

(defun warashi-chelly-workspace--parse-create (output)
  "OUTPUT (`chelly-handoff create' の出力) から作られた clone のパスを返す。"
  (when-let* ((line (seq-find (lambda (line) (not (string-empty-p line)))
                              (reverse (split-string output "\n"))))
              ((file-name-absolute-p line)))
    (file-name-as-directory line)))

(defun warashi-chelly-workspace-create (repository name &optional commit)
  "本人の REPOSITORY の HEAD から handoff NAME の専用 clone を作る。
COMMIT が非 nil なら、その commit から作る。
作られた clone のディレクトリを返す。"
  (when (file-remote-p repository)
    (user-error "chelly-handoff must run on the local host, not over TRAMP"))
  (unless (warashi-chelly-workspace-available-p)
    (user-error "%s is not installed on this host"
                warashi-chelly-workspace-handoff-program))
  (let ((buffer (get-buffer-create "*chelly-handoff*")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)))
    (let* ((default-directory (file-name-as-directory repository))
           (status (apply #'call-process warashi-chelly-workspace-handoff-program
                          nil buffer nil "create" name (and commit (list commit)))))
      (unless (eql status 0)
        (display-buffer buffer)
        (user-error "%s create %s failed (%s)"
                    warashi-chelly-workspace-handoff-program name status))
      (or (warashi-chelly-workspace--parse-create
           (with-current-buffer buffer (buffer-string)))
          (progn
            (display-buffer buffer)
            (user-error "%s create %s did not report the workspace path"
                        warashi-chelly-workspace-handoff-program name))))))

(provide 'warashi-chelly-workspace)
;;; warashi-chelly-workspace.el ends here
