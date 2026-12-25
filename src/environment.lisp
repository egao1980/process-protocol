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
  #+miser (miser-sys:getenv name)
  #-(or sbcl ccl ecl abcl lispworks allegro miser)
  (error 'environment-unsupported-error :name name :operation :read))

(defun environment-variable (name)
  "The value of the environment variable NAME in this process, or NIL when
it is not set."
  (check-type name string)
  (%getenv name))

#+ccl
(defun %ccl-environ ()
  "The C `environ' array as strings."
  (let ((env (ccl:%get-ptr
              #+darwin (ccl:external-call "_NSGetEnviron" :address)
              #-darwin (ccl:foreign-symbol-address "environ"))))
    (loop for i from 0
          for p = (ccl:%get-ptr env (* i 8))
          until (ccl:%null-ptr-p p)
          collect (ccl:%get-cstring p))))

#+abcl
(defun %abcl-environ ()
  "System.getenv() as strings. Through the public interfaces: the map's
classes are private."
  (let ((it (java:jcall (java:jmethod "java.util.Set" "iterator")
                        (java:jcall (java:jmethod "java.util.Map" "entrySet")
                                    (java:jstatic "getenv" "java.lang.System"))))
        (has-next (java:jmethod "java.util.Iterator" "hasNext"))
        (next (java:jmethod "java.util.Iterator" "next"))
        (key (java:jmethod "java.util.Map$Entry" "getKey"))
        (value (java:jmethod "java.util.Map$Entry" "getValue")))
    (loop while (java:jcall has-next it)
          collect (let ((e (java:jcall next it)))
                    (concatenate 'string (java:jcall key e) "=" (java:jcall value e))))))

(defun environment ()
  "This process's environment: a fresh list of \"NAME=VALUE\" strings, in
the order the OS keeps them (the :BASE that MERGE-ENVIRONMENT takes). Changes
made with (SETF ENVIRONMENT-VARIABLE) show. Signals
ENVIRONMENT-UNSUPPORTED-ERROR (operation :READ, no name) on a Lisp that cannot
list it."
  #+sbcl (sb-ext:posix-environ)
  #+ccl (%ccl-environ)
  #+ecl (ext:environ)
  #+abcl (%abcl-environ)
  #+miser (copy-list (miser-sys:environment))
  #-(or sbcl ccl ecl abcl miser)
  (error 'environment-unsupported-error :operation :read))

#+(and sbcl win32)
(defun %win32-setenv (name value)
  "VALUE (NIL removes) in the C runtime's table, which SB-EXT:POSIX-GETENV
reads, and in the Win32 block (SetEnvironmentVariableW), which children inherit."
  ;; (c-string :external-format :ucs-2) is what SB-WIN32's internal
  ;; SYSTEM-STRING type expands to, spelled with exported names (#51).
  (let ((crt (sb-alien:alien-funcall
              (sb-alien:extern-alien "_putenv"
                                     (function sb-alien:int sb-alien:c-string))
              ;; \"NAME=\" removes NAME.
              (concatenate 'string name "=" (or value ""))))
        (os (sb-alien:alien-funcall
             (sb-alien:extern-alien "SetEnvironmentVariableW"
                                    (function sb-alien:int
                                              (sb-alien:c-string :external-format :ucs-2)
                                              sb-alien:system-area-pointer))
             name
             (sb-sys:int-sap 0))))
    (declare (ignore os))
    (when value
      ;; _putenv with an empty value removes, so set the Win32 value as well.
      (sb-alien:alien-funcall
       (sb-alien:extern-alien "SetEnvironmentVariableW"
                              (function sb-alien:int
                                        (sb-alien:c-string :external-format :ucs-2)
                                        (sb-alien:c-string :external-format :ucs-2)))
       name value))
    (zerop crt)))

;;; ABCL. System.getenv() hands back an unmodifiable map, but the process
;;; environment can still change, in two layers:
;;; 1. the native environ (libc setenv / unsetenv, _putenv_s on Windows), which
;;;    native libraries see: through JNA when it is on the class path, else the
;;;    JDK 22+ foreign function API (java.lang.foreign);
;;; 2. Java's cached copy (java.lang.ProcessEnvironment), which System.getenv,
;;;    EXT:GETENV / UIOP and ProcessBuilder children read: the map inside the
;;;    unmodifiable view, reached with setAccessible when java.base/java.util
;;;    is opened (--add-opens), else through sun.misc.Unsafe.
;;; Both JDK paths print a one-time warning on JDK 24+ (restricted native
;;; access, Unsafe); --enable-native-access=ALL-UNNAMED and --add-opens
;;; java.base/java.util=ALL-UNNAMED java.base/java.lang=ALL-UNNAMED avoid them.

#+abcl
(progn
  (defun %abcl-field (object class-name field-name &key static)
    "The value of FIELD-NAME, a private field of CLASS-NAME (of OBJECT, or
static): setAccessible first, sun.misc.Unsafe when the module is closed."
    ;; The one place that reads JDK internals (#51). No public JDK API changes
    ;; the environment System.getenv() and ProcessBuilder children see; the
    ;; native layer (JNA / java.lang.foreign) is tried first, and a JDK that
    ;; closes these fields gives ENVIRONMENT-UNSUPPORTED-ERROR, never a crash.
    (let ((field (java:jcall "getDeclaredField" (java:jclass class-name) field-name)))
      (handler-case
          (progn (java:jcall "setAccessible" field t)
            (java:jcall "get" field (if static java:+null+ object)))
        (error ()
          (let* ((uf (java:jcall "getDeclaredField" (java:jclass "sun.misc.Unsafe") "theUnsafe"))
                 (unsafe (progn (java:jcall "setAccessible" uf t)
                           (java:jcall "get" uf java:+null+))))
            (if static
                (java:jcall "getObject" unsafe
                            (java:jcall "staticFieldBase" unsafe field)
                            (java:jcall "staticFieldOffset" unsafe field))
                (java:jcall "getObject" unsafe object
                            (java:jcall "objectFieldOffset" unsafe field))))))))

  (defun %abcl-map-put (map name value)
    ;; Through the public java.util.Map method: the map's own class is private.
    (if value
        (java:jcall (java:jmethod "java.util.Map" "put" "java.lang.Object" "java.lang.Object")
                    map name value)
        (java:jcall (java:jmethod "java.util.Map" "remove" "java.lang.Object") map name)))

  (defun %abcl-java-setenv (name value)
    "Layer 2. → NIL, or a string saying why it failed."
    (handler-case
        (let ((m (%abcl-field (java:jstatic "getenv" "java.lang.System")
                              "java.util.Collections$UnmodifiableMap" "m")))
          (%abcl-map-put m name value)
          (when (windows-p)
            ;; System.getenv(name) reads this case-insensitive copy there.
            (%abcl-map-put (%abcl-field nil "java.lang.ProcessEnvironment"
                                        "theCaseInsensitiveEnvironment" :static t)
                           name value))
          nil)
      (error (e)
        (format nil "Java's environment map: ~a (try --add-opens java.base/java.util=ALL-UNNAMED)" e))))

  (defun %abcl-jna-call (function args)
    (let ((f (java:jstatic "getFunction" "com.sun.jna.Function"
                           (if (windows-p) "msvcrt" "c") function)))
      (java:jcall "invokeInt" f (java:jnew-array-from-list "java.lang.Object" args))))

  (defun %abcl-ffm-call (function args)
    "FUNCTION (int result; string or integer ARGS) through java.lang.foreign."
    (let* ((linker (java:jstatic "nativeLinker" "java.lang.foreign.Linker"))
           (symbol (java:jcall "find" (java:jcall "defaultLookup" linker) function))
           (int (java:jfield "java.lang.foreign.ValueLayout" "JAVA_INT"))
           (address (java:jfield "java.lang.foreign.ValueLayout" "ADDRESS"))
           (descriptor (java:jstatic "of" "java.lang.foreign.FunctionDescriptor" int
                                     (java:jnew-array-from-list
                                      "java.lang.foreign.MemoryLayout"
                                      (mapcar (lambda (a) (if (stringp a) address int)) args))))
           (arena (java:jstatic "ofConfined" "java.lang.foreign.Arena")))
      (unless (java:jcall "isPresent" symbol)
        (error "no native ~a" function))
      (unwind-protect
           (java:jcall "invokeWithArguments"
                       (java:jcall "downcallHandle" linker (java:jcall "get" symbol) descriptor
                                   (java:jnew-array "java.lang.foreign.Linker$Option" 0))
                       (java:jnew-array-from-list
                        "java.lang.Object"
                        (mapcar (lambda (a)
                                  (if (stringp a)
                                      (java:jcall "allocateFrom" arena a)
                                      (java:jnew "java.lang.Integer" a)))
                                args)))
        (java:jcall "close" arena))))

  (defun %abcl-native-setenv (name value)
    "Layer 1. → NIL, or a string saying why it failed."
    (multiple-value-bind (function args)
        (cond ((windows-p) (values "_putenv_s" (list name (or value ""))))
              (value (values "setenv" (list name value 1)))
              (t (values "unsetenv" (list name))))
      (let ((jna (ignore-errors (java:jclass "com.sun.jna.Function"))))
        (handler-case
            (let ((r (if jna (%abcl-jna-call function args) (%abcl-ffm-call function args))))
              (if (eql r 0) nil (format nil "~a returned ~a" function r)))
          (error (e)
            (format nil "native ~a via ~:[java.lang.foreign (JDK 22+)~;JNA~]: ~a"
                    function jna e))))))

  (defun %abcl-setenv (name value)
    (let ((native (%abcl-native-setenv name value))
          (java (%abcl-java-setenv name value)))
      (if (and native java)
          (error 'environment-unsupported-error
                 :name name :operation (if value :set :unset)
                 :reason (format nil "~a; ~a" native java))
          t))))

#+miser
(defun %miser-setenv (name value)
  "Set or remove NAME through (SETF MISER-SYS:GETENV), the VM's own setenv on
every platform (#39: a Windows process has no libc setenv). UIOP and
children see the change. → T on success, NIL when the OS refuses."
  (handler-case (progn (setf (miser-sys:getenv name) value) t)
    (simple-error () nil)))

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
  #+abcl (%abcl-setenv name value)
  #+miser (%miser-setenv name value)
  #-(or sbcl ccl ecl lispworks abcl miser)
  (error 'environment-unsupported-error :name name :operation (if value :set :unset)))

(defun (setf environment-variable) (value name)
  "Set the environment variable NAME of this process to the string VALUE; a
NIL VALUE removes it (as a NIL value in MERGE-ENVIRONMENT). Children started
afterwards inherit the change. Signals ENVIRONMENT-UNSUPPORTED-ERROR where the
Lisp cannot change its environment (on ABCL only when both the native and the
Java layer fail; ENVIRONMENT-UNSUPPORTED-ERROR-REASON says why), and PROCESS-ERROR when the OS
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
