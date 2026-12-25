(in-package process-protocol/tests)

;;; #50: an explicit runtime, core and home (a saved executable).
;;; Contract tests: see runtime-brief.md, "Explicit runtime".

(defmacro with-clean-runtime (() &body body)
  "BODY with no explicit runtime before and after."
  `(unwind-protect (progn (process-protocol:use-lisp-runtime) ,@body)
     (process-protocol:use-lisp-runtime)))

(defun %scratch-file (name)
  "An empty file NAME in a fresh temporary directory: a stand-in for a
saved executable with no contrib tree beside it."
  (let* ((dir (uiop:ensure-directory-pathname
               (merge-pathnames (symbol-name (gensym "PP-RUNTIME-"))
                                (uiop:temporary-directory))))
         (file (merge-pathnames name dir)))
    (ensure-directories-exist file)
    (close (open file :direction :output :if-exists :supersede))
    (truename file)))

(defun %child-reports (argv)
  "Run ARGV plus a form that prints the implementation type; its output."
  (uiop:run-program
   (append argv (list #+ecl "-eval" #-ecl "--eval"
                      "(progn (princ (lisp-implementation-type)) (finish-output))")
           #+ecl '("-eval" "(ext:quit)") #+abcl '("--eval" "(ext:quit)"))
   :input nil :output :string))

#+sbcl
(defmacro as-saved-executable ((file) &body body)
  "BODY as in a saved SBCL executable FILE: runtime and core are both FILE.
SB-EXT:*RUNTIME-PATHNAME* is a global, so it is set and put back."
  (let ((runtime (gensym)) (core (gensym)))
    `(let ((,runtime sb-ext:*runtime-pathname*) (,core sb-ext:*core-pathname*))
       (unwind-protect
            (progn (setf sb-ext:*runtime-pathname* ,file sb-ext:*core-pathname* ,file)
              ,@body)
         (setf sb-ext:*runtime-pathname* ,runtime sb-ext:*core-pathname* ,core)))))

(deftest lisp-runtime-defaults-to-discovery
  (with-clean-runtime ()
    (ok (equal '(:runtime nil :core nil :home nil) (process-protocol:lisp-runtime))
        "nothing explicit by default")
    (let ((discovered (process-protocol:fresh-image-command))
          (home (process-protocol:lisp-home)))
      (ok (eq t (process-protocol:use-lisp-runtime)) "→ T")
      (ok (equal discovered (process-protocol:fresh-image-command))
          "no keys: discovery as before")
      (ok (equal home (process-protocol:lisp-home))))))

(deftest use-lisp-runtime-stores-absolute-pathnames
  (with-clean-runtime ()
    (let* ((file (%scratch-file "app"))
           (dir (uiop:pathname-directory-pathname file)))
      (process-protocol:use-lisp-runtime :runtime (uiop:native-namestring file)
                                         :core file
                                         :home (uiop:native-namestring dir))
      (destructuring-bind (&key runtime core home) (process-protocol:lisp-runtime)
        (ok (and (pathnamep runtime) (uiop:pathname-equal file runtime))
            "a native namestring becomes a pathname")
        (ok (and (pathnamep core) (uiop:pathname-equal file core)))
        (ok (and (pathnamep home) (uiop:directory-pathname-p home)
                 (uiop:pathname-equal dir home))
            "HOME is a directory pathname, also from a namestring without a slash"))
      (ok (equal (list :runtime nil :core nil :home nil)
                 (progn (process-protocol:use-lisp-runtime) (process-protocol:lisp-runtime)))
          "no keys clears every explicit value"))))

(deftest use-lisp-runtime-refuses-relative-paths
  (with-clean-runtime ()
    (ok (signals (process-protocol:use-lisp-runtime :runtime "bin/sbcl")
                 'process-protocol:process-error))
    (ok (signals (process-protocol:use-lisp-runtime :core #p"sbcl.core")
                 'process-protocol:process-error))
    (ok (signals (process-protocol:use-lisp-runtime :home "lib/sbcl/")
                 'process-protocol:process-error))
    (ok (signals (process-protocol:use-lisp-runtime :runtime 42)
                 'process-protocol:process-error)
        "not a pathname designator")
    (ok (equal '(:runtime nil :core nil :home nil) (process-protocol:lisp-runtime))
        "a refused call changes nothing")))

(deftest explicit-home-wins
  (with-clean-runtime ()
    (let* ((file (%scratch-file "app"))
           (dir (uiop:pathname-directory-pathname file)))
      (process-protocol:use-lisp-runtime :home dir)
      (ok (uiop:pathname-equal (truename dir) (process-protocol:lisp-home))
          "LISP-HOME is the explicit directory")
      (process-protocol:use-lisp-runtime
       :home (merge-pathnames "missing/" dir))
      (ng (process-protocol:lisp-home) "a missing explicit home is NIL, not discovery"))))

(deftest explicit-runtime-missing-gives-no-command
  (with-clean-runtime ()
    (let ((gone (merge-pathnames "gone" (%scratch-file "app"))))
      (process-protocol:use-lisp-runtime :runtime gone)
      (ng (process-protocol:fresh-image-command)
          "an explicit runtime that does not exist: NIL, never the discovered one"))))

(deftest explicit-runtime-keeps-the-environment
  (with-clean-runtime ()
    (let ((sbcl-home (uiop:getenv "SBCL_HOME"))
          (classpath (uiop:getenv "CLASSPATH"))
          (file (%scratch-file "app")))
      (process-protocol:use-lisp-runtime :runtime file :core file
                                         :home (uiop:pathname-directory-pathname file))
      (process-protocol:fresh-image-command)
      (process-protocol:lisp-home)
      (ok (equal sbcl-home (uiop:getenv "SBCL_HOME")))
      (ok (equal classpath (uiop:getenv "CLASSPATH"))))))

#+sbcl
(deftest saved-executable-uses-the-explicit-runtime
  (with-clean-runtime ()
    (let ((runtime (truename sb-ext:*runtime-pathname*))
          (core (truename sb-ext:*core-pathname*))
          (home (process-protocol:lisp-home))
          (app (%scratch-file "app")))
      (ok home "this SBCL has a home")
      ;; A saved executable: runtime and core are both the image file.
      (as-saved-executable (app)
                           (ng (process-protocol:fresh-image-command) "discovery: no command")
                           (ng (process-protocol:lisp-home) "discovery: no home")
                           (process-protocol:use-lisp-runtime :runtime runtime :core core :home home)
                           (let ((argv (process-protocol:fresh-image-command)))
                             (ok (equal (list (uiop:native-namestring runtime) "--core" (uiop:native-namestring core))
                                        (subseq argv 0 3))
                                 "the explicit runtime and core lead the command")
                             (ok (member "--no-userinit" argv :test #'equal) "same flags as discovery")
                             (ok (search "SBCL" (%child-reports argv)) "the child starts"))
                           (ok (uiop:pathname-equal home (process-protocol:lisp-home)) "the explicit home")
                           (ok (uiop:pathname-equal app sb-ext:*runtime-pathname*)
                               "SB-EXT variables are left alone")))))

#+sbcl
(deftest explicit-core-only-finds-home-beside-it
  (with-clean-runtime ()
    (let ((core (truename sb-ext:*core-pathname*))
          (home (process-protocol:lisp-home))
          (app (%scratch-file "app")))
      (as-saved-executable (app)
                           (process-protocol:use-lisp-runtime :core core)
                           (ok (uiop:pathname-equal home (process-protocol:lisp-home))
                               "no explicit home: looked up beside the explicit core")
                           (let ((argv (process-protocol:fresh-image-command)))
                             (ok (equal (list (uiop:native-namestring app) "--core" (uiop:native-namestring core))
                                        (subseq argv 0 3))
                                 "no explicit runtime: the discovered one with the explicit core"))
                           (process-protocol:use-lisp-runtime :runtime app :core app)
                           (ng (process-protocol:fresh-image-command)
                               "explicit runtime = explicit core: still an embedded application")))))

#+ccl
(deftest ccl-explicit-kernel-and-image
  (with-clean-runtime ()
    (let ((discovered (process-protocol:fresh-image-command)))
      (process-protocol:use-lisp-runtime
       :runtime (truename (first ccl:*command-line-argument-list*))
       :core (truename ccl:*heap-image-name*))
      (ok (equal discovered (process-protocol:fresh-image-command))
          "the same kernel and image as discovery give the same command"))))
