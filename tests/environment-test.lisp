(in-package #:process-protocol/tests)

(defparameter *var* "PROCESS_PROTOCOL_ENV_TEST")

(defun %child-sees (name)
  "The value of NAME in a child shell, or NIL."
  (let ((out (string-right-trim
              '(#\Return #\Newline)
              (uiop:run-program (if (process-protocol:windows-p)
                                    (list "cmd" "/c" (format nil "if defined ~a (echo [%~a%]) else (echo NONE)" name name))
                                    (list "/bin/sh" "-c" (format nil "if [ -n \"${~a+x}\" ]; then echo \"[$~a]\"; else echo NONE; fi" name name)))
                                :output :string))))
    (if (string= out "NONE") nil (string-trim "[]" out))))

(deftest environment-variable-reads
  "Reading works on every supported Lisp (Miser too: Rove reads EMACS at load)."
  (ok (stringp (process-protocol:environment-variable "PATH")))
  (ok (equal (uiop:getenv "PATH") (process-protocol:environment-variable "PATH"))
      "same value as UIOP")
  (ng (process-protocol:environment-variable "PROCESS_PROTOCOL_TEST_NEVER_SET_7f3a")))

(deftest set-and-unset-environment-variable
  (unwind-protect
       (progn
         (ng (process-protocol:environment-variable *var*))
         (ng (process-protocol:unset-environment-variable *var*) "not set")
         (ok (equal "one two" (setf (process-protocol:environment-variable *var*) "one two")))
         (ok (equal "one two" (process-protocol:environment-variable *var*)))
         (ok (equal "one two" (uiop:getenv *var*)) "UIOP sees it")
         (ok (equal "one two" (%child-sees *var*)) "a child inherits it")
         (ok (process-protocol:unset-environment-variable *var*))
         (ng (process-protocol:environment-variable *var*))
         (ng (uiop:getenv *var*))
         (ng (%child-sees *var*) "a child no longer sees it")
         (setf (process-protocol:environment-variable *var*) "x")
         (ok (null (setf (process-protocol:environment-variable *var*) nil)))
         (ng (process-protocol:environment-variable *var*) "a NIL value removes it"))
    (ignore-errors (process-protocol:unset-environment-variable *var*))))

(deftest environment-lists-this-process
  (let ((env (process-protocol:environment)))
    (ok (every #'stringp env))
    (ok (every (lambda (s) (position #\= s :start 1)) env) "every entry is NAME=VALUE")
    (ok (member (concatenate 'string "PATH=" (process-protocol:environment-variable "PATH"))
                env :test #'string-equal)
        "PATH is there with its value (any case on Windows)"))
  (flet ((entry () (find-if (lambda (s) (and (> (length s) (length *var*))
                                             (string= *var* s :end2 (length *var*))
                                             (char= #\= (char s (length *var*)))))
                            (process-protocol:environment))))
    (unwind-protect
         (progn
           (ng (entry))
           (setf (process-protocol:environment-variable *var*) "a=b c")
           (ok (equal (concatenate 'string *var* "=a=b c") (entry)) "a set variable shows")
           (process-protocol:unset-environment-variable *var*)
           (ng (entry) "an unset one is gone"))
      (ignore-errors (process-protocol:unset-environment-variable *var*)))))

#+abcl
(deftest abcl-native-environment-layer
  "The libc environ changes too (what native libraries read)."
  (unwind-protect
       (progn
         (setf (process-protocol:environment-variable *var*) "native")
         (ok (null (process-protocol::%abcl-native-setenv *var* "native2")) "native setenv works")
         (ok (null (process-protocol::%abcl-native-setenv *var* nil)) "native unsetenv works"))
    (ignore-errors (process-protocol:unset-environment-variable *var*))))

(deftest environment-variable-bad-names
  (ok (signals (setf (process-protocol:environment-variable "A=B") "x")
               'process-protocol:process-error))
  (ok (signals (setf (process-protocol:environment-variable "") "x")
               'process-protocol:process-error)))
