(in-package #:process-protocol)

;;; The running process's own environment. UIOP reads it (GETENV) and sets it
;;; (SETF GETENV, which needs sb-posix on SBCL) but cannot remove a variable;
;;; these do all three with each Lisp's own binding, no contrib.

(defun %getenv (name)
  #+sbcl (sb-ext:posix-getenv name)
  #+ccl (ccl:getenv name)
  #+ecl (ext:getenv name)
  #+abcl (ext:getenv name)
  #+lispworks (lispworks:environment-variable name)
  #+allegro (sys:getenv name)
  #-(or sbcl ccl ecl abcl lispworks allegro)
  (error 'environment-unsupported-error :name name :operation :read))

(defun environment-variable (name)
  "The value of the environment variable NAME in this process, or NIL when
it is not set."
  (check-type name string)
  (%getenv name))

#+(and sbcl win32)
(defun %win32-setenv (name value)
  "VALUE (NIL removes) in the C runtime's table, which SB-EXT:POSIX-GETENV
reads, and in the Win32 block (SetEnvironmentVariableW), which children inherit."
  (let ((crt (sb-alien:alien-funcall
              (sb-alien:extern-alien "_putenv"
                                     (function sb-alien:int sb-alien:c-string))
              ;; \"NAME=\" removes NAME.
              (concatenate 'string name "=" (or value ""))))
        (os (sb-alien:alien-funcall
             (sb-alien:extern-alien "SetEnvironmentVariableW"
                                    (function sb-alien:int sb-win32::system-string
                                              sb-alien:system-area-pointer))
             name
             (sb-sys:int-sap 0))))
    (declare (ignore os))
    (when value
      ;; _putenv with an empty value removes, so set the Win32 value as well.
      (sb-alien:alien-funcall
       (sb-alien:extern-alien "SetEnvironmentVariableW"
                              (function sb-alien:int sb-win32::system-string
                                        sb-win32::system-string))
       name value))
    (zerop crt)))

(defun %setenv (name value)
  "Set NAME to VALUE, or remove it when VALUE is NIL. → true on success."
  #+(and sbcl (not win32))
  (zerop (if value
             (sb-alien:alien-funcall
              (sb-alien:extern-alien "setenv" (function sb-alien:int sb-alien:c-string
                                                        sb-alien:c-string sb-alien:int))
              name value 1)
             (sb-alien:alien-funcall
              (sb-alien:extern-alien "unsetenv" (function sb-alien:int sb-alien:c-string))
              name)))
  #+(and sbcl win32) (%win32-setenv name value)
  #+ccl (progn (if value (ccl:setenv name value) (ccl:unsetenv name)) t)
  ;; ECL: a NIL value calls unsetenv(3).
  #+ecl (progn (ext:setenv name value) t)
  #+lispworks (progn (hcl:setenv name value) t)
  ;; ABCL: the JVM environment is read-only.
  #-(or sbcl ccl ecl lispworks)
  (error 'environment-unsupported-error :name name :operation (if value :set :unset)))

(defun (setf environment-variable) (value name)
  "Set the environment variable NAME of this process to the string VALUE; a
NIL VALUE removes it (as a NIL value in MERGE-ENVIRONMENT). Children started
afterwards inherit the change. Signals ENVIRONMENT-UNSUPPORTED-ERROR where the
Lisp cannot change its environment (ABCL), and PROCESS-ERROR when the OS
refuses (a NAME with \"=\", say)."
  (check-type name string)
  (check-type value (or null string))
  (when (or (zerop (length name)) (find #\= name))
    (error 'process-error :message (format nil "bad environment variable name ~s" name)))
  (unless (%setenv name value)
    (error 'process-error :message (format nil "could not ~:[unset~;set~] ~a" value name)))
  value)

(defun unset-environment-variable (name)
  "Remove the environment variable NAME from this process. → T when it was
set, NIL when it was not (nothing changes then). Same conditions as
\(SETF ENVIRONMENT-VARIABLE)."
  (check-type name string)
  (when (environment-variable name)
    (setf (environment-variable name) nil)
    t))
