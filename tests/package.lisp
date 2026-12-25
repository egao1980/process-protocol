(defpackage #:process-protocol/tests
  (:use #:cl #:rove))

(in-package process-protocol/tests)

;;; What to append to PROCESS-PROTOCOL:FRESH-IMAGE-COMMAND (#55): ECL spells
;;; its options with one dash.
(defun child-load-args (script)
  "Arguments that load SCRIPT (a native namestring) in a child Lisp."
  (list #+ecl "-load" #-ecl "--load" script))

(defun child-eval-args (&rest forms)
  "Arguments that evaluate each of FORMS (strings) in a child Lisp, in order."
  (loop for form in forms append (list #+ecl "-eval" #-ecl "--eval" form)))

(in-package #:process-protocol/tests)
