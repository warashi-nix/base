;;; warashi-promptpane-test.el --- eshell で動くエージェントへの入力欄のテスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'eshell)
(require 'warashi-promptpane)

(defun warashi-promptpane-test--wait-for (predicate)
  "PREDICATE が non-nil を返すまで process の出力を待つ。5 秒で諦める。"
  (let ((deadline (+ (float-time) 5)))
    (while (and (not (funcall predicate)) (< (float-time) deadline))
      (accept-process-output nil 0.1))))

(defun warashi-promptpane-test--read (file)
  "FILE の中身。FILE がまだなければ空文字列。"
  (with-temp-buffer
    (when (file-exists-p file)
      (insert-file-contents file))
    (buffer-string)))

(defmacro warashi-promptpane-test--with-eshell (&rest body)
  "eshell のバッファを送り先にして入力欄を開き、入力欄で BODY を評価する。
BODY の中では `target' が送り先のバッファ、`received' が前面のコマンドが受け取った
内容を書くファイル。"
  (declare (indent 0))
  `(let* ((dir (file-name-as-directory (make-temp-file "warashi-promptpane-test" t)))
          (received (expand-file-name "received" dir))
          (target (let ((default-directory dir)) (eshell t))))
     (unwind-protect
         (save-window-excursion
           (switch-to-buffer target)
           (warashi-promptpane-open)
           (unwind-protect
               (progn ,@body)
             (when-let* ((pane (warashi-promptpane--buffer target)))
               (kill-buffer pane))))
       (let ((kill-buffer-query-functions nil))
         (when (buffer-live-p target)
           (kill-buffer target)))
       (delete-directory dir t))))

(defun warashi-promptpane-test--run-in-foreground (target file)
  "TARGET の eshell で、受け取った内容を FILE に書き続けるコマンドを前面で動かす。"
  (with-current-buffer target
    (goto-char (point-max))
    (insert (format "sh -c 'exec cat > %s'" (shell-quote-argument file)))
    (eshell-send-input)
    (warashi-promptpane-test--wait-for #'eshell-head-process)))

(ert-deftest warashi-promptpane-test-open-below-target ()
  (warashi-promptpane-test--with-eshell
    (should (eq major-mode 'warashi-promptpane-mode))
    (should (equal default-directory (buffer-local-value 'default-directory target)))
    (should (eq (window-in-direction 'above) (get-buffer-window target)))))

(ert-deftest warashi-promptpane-test-open-reuses-pane ()
  (warashi-promptpane-test--with-eshell
    (insert "書きかけ")
    (let ((pane (current-buffer)))
      (select-window (get-buffer-window target))
      (warashi-promptpane-open)
      (should (eq (current-buffer) pane))
      (should (equal (buffer-string) "書きかけ")))))

(ert-deftest warashi-promptpane-test-open-refuses-non-eshell ()
  (with-temp-buffer
    (should-error (warashi-promptpane-open) :type 'user-error)))

(ert-deftest warashi-promptpane-test-send-delivers-and-clears ()
  (warashi-promptpane-test--with-eshell
    (warashi-promptpane-test--run-in-foreground target received)
    (insert "一行目\n二行目")
    (warashi-promptpane-send)
    (warashi-promptpane-test--wait-for
     (lambda () (equal (warashi-promptpane-test--read received) "一行目\n二行目\n")))
    (should (equal (warashi-promptpane-test--read received) "一行目\n二行目\n"))
    (should (equal (buffer-string) ""))
    (should (eq major-mode 'warashi-promptpane-mode))))

(ert-deftest warashi-promptpane-test-send-ignores-blank ()
  (warashi-promptpane-test--with-eshell
    (warashi-promptpane-test--run-in-foreground target received)
    (insert " \n")
    (warashi-promptpane-send)
    (accept-process-output nil 0.2)
    (should (equal (warashi-promptpane-test--read received) ""))))

(ert-deftest warashi-promptpane-test-send-refuses-without-foreground ()
  (warashi-promptpane-test--with-eshell
    (insert "echo こんにちは")
    (should-error (warashi-promptpane-send) :type 'user-error)
    (should (equal (buffer-string) "echo こんにちは"))
    (should-not (with-current-buffer target
                  (save-excursion
                    (goto-char (point-min))
                    (search-forward "こんにちは" nil t))))))

(ert-deftest warashi-promptpane-test-send-refuses-dead-target ()
  (warashi-promptpane-test--with-eshell
    (insert "こんにちは")
    (let ((kill-buffer-query-functions nil))
      (kill-buffer target))
    (should-error (warashi-promptpane-send) :type 'user-error)
    (should (equal (buffer-string) "こんにちは"))))

(ert-deftest warashi-promptpane-test-abort-discards-and-closes ()
  (warashi-promptpane-test--with-eshell
    (insert "こんにちは")
    (warashi-promptpane-abort)
    (should (eq (current-buffer) target))
    (should-not (warashi-promptpane--buffer target))))

(defun warashi-promptpane-test--send (text)
  "TEXT を書いて送ったことにする。"
  (insert text)
  (cl-letf (((symbol-function 'warashi-promptpane--deliver) #'ignore))
    (warashi-promptpane-send)))

(ert-deftest warashi-promptpane-test-history-walks-back-and-forth ()
  (let ((warashi-promptpane-history nil))
    (warashi-promptpane-test--with-eshell
      (warashi-promptpane-test--send "一つ目")
      (warashi-promptpane-test--send "二つ目")
      (insert "書きかけ")
      (warashi-promptpane-previous-history)
      (should (equal (buffer-string) "二つ目"))
      (warashi-promptpane-previous-history)
      (should (equal (buffer-string) "一つ目"))
      (should-error (warashi-promptpane-previous-history) :type 'user-error)
      (warashi-promptpane-next-history)
      (should (equal (buffer-string) "二つ目"))
      (warashi-promptpane-next-history)
      (should (equal (buffer-string) "書きかけ"))
      (should-error (warashi-promptpane-next-history) :type 'user-error))))

(ert-deftest warashi-promptpane-test-history-starts-over-after-send ()
  (let ((warashi-promptpane-history nil))
    (warashi-promptpane-test--with-eshell
      (warashi-promptpane-test--send "一つ目")
      (warashi-promptpane-test--send "二つ目")
      (warashi-promptpane-previous-history)
      (warashi-promptpane-previous-history)
      (warashi-promptpane-test--send "")
      (warashi-promptpane-previous-history)
      (should (equal (buffer-string) "一つ目"))
      (warashi-promptpane-previous-history)
      (should (equal (buffer-string) "二つ目")))))

(ert-deftest warashi-promptpane-test-history-is-shared-within-project ()
  (let ((warashi-promptpane-history nil)
        (project (file-name-as-directory (make-temp-file "warashi-promptpane-project" t))))
    (unwind-protect
        (progn
          (make-directory (expand-file-name ".git" project))
          (make-directory (expand-file-name "sub" project))
          (warashi-promptpane-test--with-eshell
            (setq default-directory project)
            (warashi-promptpane-test--send "project で送った"))
          (warashi-promptpane-test--with-eshell
            (setq default-directory (expand-file-name "sub/" project))
            (warashi-promptpane-previous-history)
            (should (equal (buffer-string) "project で送った")))
          (warashi-promptpane-test--with-eshell
            (should-error (warashi-promptpane-previous-history) :type 'user-error)))
      (delete-directory project t))))

(ert-deftest warashi-promptpane-test-history-is-bounded-and-unique ()
  (let ((warashi-promptpane-history nil)
        (warashi-promptpane-history-length 2))
    (warashi-promptpane-test--with-eshell
      (warashi-promptpane-test--send "一つ目")
      (warashi-promptpane-test--send "二つ目")
      (warashi-promptpane-test--send "一つ目")
      (warashi-promptpane-test--send "三つ目")
      (should (equal (mapcar #'cdr warashi-promptpane-history)
                     '(("三つ目" "一つ目")))))))

(ert-deftest warashi-promptpane-test-history-survives-restart ()
  (let ((warashi-promptpane-history nil))
    (warashi-promptpane-test--with-eshell
      (warashi-promptpane-test--send (propertize "色付き" 'face 'bold))
      (should (equal (car (read-from-string (prin1-to-string warashi-promptpane-history)))
                     warashi-promptpane-history))
      (should-not (text-properties-at 0 (cadar warashi-promptpane-history))))))

(defun warashi-promptpane-test--write (file)
  "空の FILE を、途中の directory ごと作る。"
  (make-directory (file-name-directory file) t)
  (write-region "" nil file))

(defun warashi-promptpane-test--completions (text)
  "入力欄に TEXT を書いた時点で補完できる候補。補完しなければ :none。"
  (erase-buffer)
  (insert text)
  (if-let* ((capf (run-hook-wrapped 'completion-at-point-functions
                                    (lambda (f) (funcall f)))))
      (pcase-let ((`(,start ,end ,table . ,_) capf))
        (all-completions (buffer-substring start end) table))
    :none))

(defmacro warashi-promptpane-test--with-claude (&rest body)
  "利用者と project の両方に skill とコマンドを置いた状態で、入力欄で BODY を評価する。"
  (declare (indent 0))
  `(let* ((home (file-name-as-directory (make-temp-file "warashi-promptpane-claude" t)))
          (warashi-promptpane-claude-directory home)
          (warashi-promptpane-builtin-commands '("clear" "compact")))
     (unwind-protect
         (warashi-promptpane-test--with-eshell
           (make-directory (expand-file-name ".git" default-directory))
           (warashi-promptpane-test--write (expand-file-name "skills/pair/SKILL.md" home))
           (warashi-promptpane-test--write (expand-file-name "commands/deploy.md" home))
           (warashi-promptpane-test--write
            (expand-file-name ".claude/skills/review/SKILL.md" default-directory))
           (warashi-promptpane-test--write
            (expand-file-name ".claude/commands/frontend/fix.md" default-directory))
           (warashi-promptpane-test--write (expand-file-name "src/main.go" default-directory))
           ,@body)
       (delete-directory home t))))

(ert-deftest warashi-promptpane-test-complete-slash-commands ()
  (warashi-promptpane-test--with-claude
    (should (equal (sort (warashi-promptpane-test--completions "/") #'string<)
                   '("/clear" "/compact" "/deploy" "/fix" "/pair" "/review")))
    (should (equal (warashi-promptpane-test--completions "/c")
                   '("/clear" "/compact")))))

(ert-deftest warashi-promptpane-test-complete-paths ()
  (warashi-promptpane-test--with-claude
    (should (equal (warashi-promptpane-test--completions "見て src/ma")
                   '("main.go")))
    (should (member "src/" (warashi-promptpane-test--completions "見て ./")))
    (should (equal (warashi-promptpane-test--completions "/clear して src/m")
                   '("main.go")))))

(ert-deftest warashi-promptpane-test-no-completion-for-words ()
  (warashi-promptpane-test--with-claude
    (should (eq :none (warashi-promptpane-test--completions "こんにちは")))
    (should (eq :none (warashi-promptpane-test--completions "見て src")))))

(ert-deftest warashi-promptpane-test-keys ()
  (should (eq #'warashi-promptpane-send
              (keymap-lookup warashi-promptpane-mode-map "C-c C-c")))
  (should (eq #'warashi-promptpane-abort
              (keymap-lookup warashi-promptpane-mode-map "C-c C-k")))
  (should (eq #'warashi-promptpane-previous-history
              (keymap-lookup warashi-promptpane-mode-map "M-p")))
  (should (eq #'warashi-promptpane-next-history
              (keymap-lookup warashi-promptpane-mode-map "M-n"))))

;;; warashi-promptpane-test.el ends here
