(in-package process-protocol/tests)

;;; #48: text pipes default to the current locale's encoding.
;;; Contract tests: see encoding-brief.md.

(deftest default-external-format-follows-the-locale
  (locale-protocol:with-locale-parameters (:encoding :euc-jp)
    (ok (eq :euc-jp (process-protocol:default-external-format))
        "the current locale's :encoding"))
  (locale-protocol:with-locale-parameters (:encoding :windows-1251)
    (ok (eq :windows-1251 (process-protocol:default-external-format))
        "IANA keywords pass through unchanged")))

(deftest default-external-format-utf-8-without-a-codeset
  (locale-protocol:with-locale "de-DE"
    (ok (eq :utf-8 (process-protocol:default-external-format))
        "no :encoding on the locale: the registered default")))

(deftest default-external-format-explicit-locale
  (let ((ja (locale-protocol:locale-with-parameters "ja-JP" :encoding :shift_jis)))
    (locale-protocol:with-locale-parameters (:encoding :euc-kr)
      (ok (eq :shift_jis (process-protocol:default-external-format ja))
          "an explicit LOCALE argument wins over the current one"))))

(deftest default-external-format-read-at-call-time
  (let ((outer (locale-protocol:with-locale-parameters (:encoding :iso-8859-15)
                 (process-protocol:default-external-format))))
    (ok (eq :iso-8859-15 outer))
    (locale-protocol:with-locale "en-US"
      (ok (eq :utf-8 (process-protocol:default-external-format))
          "not cached from an earlier call"))))

(deftest default-external-format-leaves-the-environment
  (let ((lang (uiop:getenv "LANG")) (lc-all (uiop:getenv "LC_ALL")))
    (locale-protocol:with-locale-parameters (:encoding :euc-jp)
      (process-protocol:default-external-format))
    (ok (equal lang (uiop:getenv "LANG")) "a child's LANG is not this locale")
    (ok (equal lc-all (uiop:getenv "LC_ALL")))))
