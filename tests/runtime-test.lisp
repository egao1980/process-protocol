(in-package #:process-protocol/tests)

(defun public-runtime-function (name)
  (do-external-symbols (symbol :process-protocol)
    (when (and (string= name (symbol-name symbol)) (fboundp symbol))
      (return (symbol-function symbol)))))

(deftest runtime-home-identifies-the-running-lisp
  (let ((home (public-runtime-function "LISP-HOME"))
        (before (uiop:getenv "SBCL_HOME")))
    (ok home "export LISP-HOME")
    (when home
      (let ((dir (funcall home)))
        (ok (or (null dir) (and (pathnamep dir) (uiop:absolute-pathname-p dir)
                                (uiop:directory-pathname-p dir) (uiop:directory-exists-p dir))))
        #+sbcl
        (ok (and dir (probe-file (merge-pathnames "contrib/asdf.fasl" dir)))
            "the returned home contains this SBCL's ASDF contrib")
        (ok (equal before (uiop:getenv "SBCL_HOME")))))))

(deftest fresh-image-command-starts-the-same-lisp
  (let ((command (public-runtime-function "FRESH-IMAGE-COMMAND"))
        (before (uiop:getenv "CLASSPATH")))
    (ok command "export FRESH-IMAGE-COMMAND")
    (when command
      (let ((argv (funcall command)))
        (ok (equal before (uiop:getenv "CLASSPATH")))
        (ok (or (null argv) (and (listp argv) (every #'stringp argv)
                                 (uiop:absolute-pathname-p (first argv)))))
        #+sbcl
        (if (uiop:pathname-equal (truename sb-ext:*runtime-pathname*) (truename sb-ext:*core-pathname*))
            (ok (null argv) "an embedded application cannot relaunch itself")
            (ok argv "standalone SBCL can start a clean image"))
        #+(or ccl ecl abcl)
        (when argv (ok (probe-file (first argv))))
        #+(or sbcl ccl ecl abcl)
        (when argv
          (let* ((marker (symbol-name (gensym "RUNTIME-PROBE-")))
                 (form (format nil "(progn (format t ~s ~s (lisp-implementation-type) (lisp-implementation-version)) ~a (finish-output))"
                               "~a|~a|~a|" marker
                               #+sbcl "(princ (sb-ext:dynamic-space-size))" #-sbcl "nil"))
                 (args (append argv (list #+ecl "-eval" #-ecl "--eval" form)
                               #+ecl '("-eval" "(ext:quit)") #+abcl '("--eval" "(ext:quit)")))
                 (out (uiop:run-program args :input nil :output :string))
                 (expected (format nil "~a|~a|~a|~a" marker (lisp-implementation-type)
                                   (lisp-implementation-version) #+sbcl (sb-ext:dynamic-space-size) #-sbcl "")))
            (ok (search expected out) "child reports its implementation, version and SBCL heap size")))))))
