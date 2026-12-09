;;; warashi-pkm-capture-contract-test.el --- 上流依存との契約テスト  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'org-id)
(require 'iso8601)
(require 'url-http)
(require 'warashi-pkm-capture)

(ert-deftest warashi-pkm-capture-contract-test-capture-format ()
  (should (equal '(0 . 1) (func-arity 'org-id-new)))
  (should (string-match-p "\\`\\[.*\\]\\'" (org-time-stamp-format t t))))

(ert-deftest warashi-pkm-capture-contract-test-json ()
  (should (equal '((a . 1)) (with-temp-buffer
                              (insert "{\"a\":1}")
                              (goto-char (point-min))
                              (json-parse-buffer :object-type 'alist :array-type 'list))))
  (should (equal "{\"a\":1}" (json-serialize '((a . 1))))))

(ert-deftest warashi-pkm-capture-contract-test-url ()
  "応答側の `url-http-response-status' と `url-http-end-of-headers' は検証しない。
url-http がこれらを defvar せずバッファローカルに setq するだけなので、
実際に通信するまで存在を確かめる術が無い。"
  (should (equal '(1 . 4) (func-arity 'url-retrieve-synchronously)))
  (should (special-variable-p 'url-request-method))
  (should (special-variable-p 'url-request-data)))

(provide 'warashi-pkm-capture-contract-test)
;;; warashi-pkm-capture-contract-test.el ends here
