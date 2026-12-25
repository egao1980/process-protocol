(in-package #:process-protocol)

(defvar *explicit-runtime* (list nil)
  "One cell, never rebound. Its CAR is NIL or the fresh plist
(:RUNTIME r :CORE c :HOME h) stored by the last USE-LISP-RUNTIME.")

(defun %runtime-file (name)
  ;; Probing a relative argv[0] would silently resolve it against the
  ;; caller's working directory, which may have changed since startup.
  (handler-case
      (let ((path (if (stringp name) (uiop:parse-native-namestring name) name)))
        (when (and path (uiop:absolute-pathname-p path)
                   (not (wild-pathname-p path)) (uiop:file-exists-p path))
          (truename path)))
    (file-error () nil)))

(defun %explicit-pathname (key value)
  ;; NIL, or VALUE as an absolute, non-wild physical pathname (a directory
  ;; for :HOME). Anything else signals PROCESS-ERROR.
  (flet ((refuse (why &optional cause)
           (error 'process-error
                  :message (format nil "USE-LISP-RUNTIME ~S ~S: ~A" key value why)
                  :cause cause)))
    (let ((path (typecase value
                  (null (return-from %explicit-pathname nil))
                  (logical-pathname (refuse "a logical pathname; give the physical one"))
                  (pathname value)
                  (string (handler-case (uiop:parse-native-namestring value)
                            (error (e) (refuse "not a native namestring" e))))
                  (t (refuse "not a pathname or a native namestring")))))
      (cond ((wild-pathname-p path) (refuse "a wild pathname"))
            ((not (uiop:absolute-pathname-p path)) (refuse "not an absolute pathname"))
            ((eq key :home) (uiop:ensure-directory-pathname path))
            (t path)))))

(defun %explicit-runtime ()
  ;; One snapshot: the three parts always come from one call.
  (or (car *explicit-runtime*) '(:runtime nil :core nil :home nil)))

#+sbcl
(defun %sbcl-home-near (file)
  ;; Prefer the installed contrib tree beside the core. A custom core can
  ;; live elsewhere, and Homebrew puts the runtime under libexec/bin/.
  (let ((path (%runtime-file file)))
    (when path
      (let* ((dir (uiop:pathname-directory-pathname path))
             (prefix (uiop:pathname-parent-directory-pathname dir)))
        (flet ((home (root)
                 (when (%runtime-file (merge-pathnames "contrib/asdf.fasl" root))
                   (truename root))))
          (or (home dir)
              (home (merge-pathnames "lib/sbcl/" prefix))
              (when (equal "libexec" (car (last (pathname-directory prefix))))
                (home (merge-pathnames "lib/sbcl/"
                                       (uiop:pathname-parent-directory-pathname prefix))))))))))

#+abcl
(defun %abcl-jar ()
  ;; A classpath can contain several jars. Ask the running Main class
  ;; where it came from and let Java decode the file URI.
  (handler-case
      (let* ((domain (java:jcall "getProtectionDomain" (java:jclass "org.armedbear.lisp.Main")))
             (source (java:jcall "getCodeSource" domain))
             (url (and source (java:jcall "getLocation" source))))
        (when (and url (equal "file" (java:jcall "getProtocol" url)))
          (%runtime-file (java:jcall "getAbsolutePath"
                                      (java:jnew "java.io.File" (java:jcall "toURI" url))))))
    (java:java-exception () nil)))

(defun lisp-home ()
  "Return the absolute directory containing this Lisp's bundled systems,
or NIL when unknown. An explicit home from USE-LISP-RUNTIME wins: its
truename when it exists, else NIL. Without one, SBCL looks beside the
effective core, then the effective runtime. Leave the running process's
environment untouched."
  (handler-case
      (destructuring-bind (&key runtime core home) (%explicit-runtime)
        (declare (ignorable runtime core))
        (if home
            (let ((dir (uiop:directory-exists-p home)))
              (and dir (truename dir)))
            (let ((home
                    #+sbcl (or (%sbcl-home-near (or core sb-ext:*core-pathname*))
                               (%sbcl-home-near (or runtime sb-ext:*runtime-pathname*)))
                    #+ccl (translate-logical-pathname "CCL:")
                    #+ecl (translate-logical-pathname "SYS:")
                    #+abcl (let ((jar (%abcl-jar)))
                             (when jar (uiop:pathname-directory-pathname jar)))
                    #-(or sbcl ccl ecl abcl) nil))
              (when (and home (uiop:absolute-pathname-p home))
                (uiop:directory-exists-p home)))))
    (file-error () nil)))

(defun %image-command ()
  ;; An explicit part replaces the discovered one. %RUNTIME-FILE gives NIL
  ;; for a missing file, so a missing explicit part never falls back.
  (destructuring-bind (&key ((:runtime explicit-runtime)) ((:core explicit-core))
                       &allow-other-keys)
      (%explicit-runtime)
    (declare (ignorable explicit-runtime explicit-core))
    #+sbcl
    (let ((runtime (%runtime-file (or explicit-runtime sb-ext:*runtime-pathname*)))
          (core (%runtime-file (or explicit-core sb-ext:*core-pathname*))))
      ;; With an embedded core the executable would restart the application.
      (when (and runtime core (not (uiop:pathname-equal runtime core)))
        (list (uiop:native-namestring runtime)
              "--core" (uiop:native-namestring core)
              "--dynamic-space-size" (format nil "~Dkb" (/ (sb-ext:dynamic-space-size) 1024))
              "--noinform" "--no-sysinit" "--no-userinit" "--non-interactive")))
    #+ccl
    (let ((kernel (%runtime-file (or explicit-runtime (first ccl:*command-line-argument-list*))))
          (image (%runtime-file (or explicit-core ccl:*heap-image-name*))))
      (when (and kernel image)
        (list (uiop:native-namestring kernel)
              "--image-name" (uiop:native-namestring image)
              "--no-init" "--batch" "--quiet")))
    #+ecl
    (let ((exe (%runtime-file (or explicit-runtime (and (plusp (ext:argc)) (ext:argv 0))))))
      (when exe
        (list (uiop:native-namestring exe) "-norc" "-nodebug")))
    #+abcl
    (handler-case
        (flet ((property (key) (java:jstatic "getProperty" "java.lang.System" key)))
          (let* ((java (if explicit-runtime
                           (%runtime-file explicit-runtime)
                           (let ((home (property "java.home")))
                             (and home (%runtime-file
                                        (merge-pathnames (if (windows-p) "bin/java.exe" "bin/java")
                                                         (uiop:ensure-directory-pathname home)))))))
                 (jar (if explicit-core (%runtime-file explicit-core) (%abcl-jar)))
                 (classpath (property "java.class.path"))
                 (separator (property "path.separator")))
            (when (and java jar classpath separator)
              (list (uiop:native-namestring java) "-cp"
                    (concatenate 'string (uiop:native-namestring jar) separator classpath)
                    "org.armedbear.lisp.Main" "--noinit" "--batch"))))
      (java:java-exception () nil))
    #-(or sbcl ccl ecl abcl) nil))

(defun fresh-image-command ()
  "Return a fresh list of strings for starting this Lisp without user
initialization. Append evaluation or load arguments directly. Return NIL
when no safe launcher is known, including an embedded SBCL application.
An explicit runtime or core from USE-LISP-RUNTIME replaces the discovered
one; an explicit one that does not exist gives NIL."
  (mapcar #'copy-seq (%image-command)))

(defun use-lisp-runtime (&key runtime core home)
  "Set the runtime, core and home used by FRESH-IMAGE-COMMAND and LISP-HOME,
process-wide, and return T. Each call replaces all three; no keys go back
to discovery. Each value is NIL (discover that part), a pathname or a
native namestring; it must be absolute and not wild, else PROCESS-ERROR is
signalled and nothing changes. HOME is stored as a directory. Existence is
checked at use. Per Lisp: SBCL runtime and core; CCL kernel and heap image;
ECL executable (core ignored); ABCL java executable and ABCL jar. The value
is kept in a saved image."
  (setf (car *explicit-runtime*)
        (list :runtime (%explicit-pathname :runtime runtime)
              :core (%explicit-pathname :core core)
              :home (%explicit-pathname :home home)))
  t)

(defun lisp-runtime ()
  "Return a fresh plist (:RUNTIME r :CORE c :HOME h) of the values set by
USE-LISP-RUNTIME, NIL for a part not given."
  (copy-list (%explicit-runtime)))
