(in-package #:process-protocol)

(defun %runtime-file (name)
  ;; Probing a relative argv[0] would silently resolve it against the
  ;; caller's working directory, which may have changed since startup.
  (handler-case
      (let ((path (if (stringp name) (uiop:parse-native-namestring name) name)))
        (when (and path (uiop:absolute-pathname-p path)
                   (not (wild-pathname-p path)) (uiop:file-exists-p path))
          (truename path)))
    (file-error () nil)))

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
or NIL when unknown. Leave the running process's environment untouched."
  (handler-case
      (let ((home
              #+sbcl (or (%sbcl-home-near sb-ext:*core-pathname*)
                         (%sbcl-home-near sb-ext:*runtime-pathname*))
              #+ccl (translate-logical-pathname "CCL:")
              #+ecl (translate-logical-pathname "SYS:")
              #+abcl (let ((jar (%abcl-jar)))
                       (when jar (uiop:pathname-directory-pathname jar)))
              #-(or sbcl ccl ecl abcl) nil))
        (when (and home (uiop:absolute-pathname-p home))
          (uiop:directory-exists-p home)))
    (file-error () nil)))

(defun %image-command ()
  #+sbcl
  (let ((runtime (%runtime-file sb-ext:*runtime-pathname*))
        (core (%runtime-file sb-ext:*core-pathname*)))
    ;; With an embedded core the executable would restart the application.
    (when (and runtime core (not (uiop:pathname-equal runtime core)))
      (list (uiop:native-namestring runtime)
            "--core" (uiop:native-namestring core)
            "--dynamic-space-size" (format nil "~Dkb" (/ (sb-ext:dynamic-space-size) 1024))
            "--noinform" "--no-sysinit" "--no-userinit" "--non-interactive")))
  #+ccl
  (let ((kernel (%runtime-file (first ccl:*command-line-argument-list*)))
        (image (%runtime-file ccl:*heap-image-name*)))
    (when (and kernel image)
      (list (uiop:native-namestring kernel)
            "--image-name" (uiop:native-namestring image)
            "--no-init" "--batch" "--quiet")))
  #+ecl
  (let ((exe (and (plusp (ext:argc)) (%runtime-file (ext:argv 0)))))
    (when exe
      (list (uiop:native-namestring exe) "-norc" "-nodebug")))
  #+abcl
  (handler-case
      (flet ((property (key) (java:jstatic "getProperty" "java.lang.System" key)))
        (let* ((home (property "java.home"))
               (java (and home (%runtime-file
                                (merge-pathnames (if (windows-p) "bin/java.exe" "bin/java")
                                                 (uiop:ensure-directory-pathname home)))))
               (jar (%abcl-jar))
               (classpath (property "java.class.path"))
               (separator (property "path.separator")))
          (when (and java jar classpath separator)
            (list (uiop:native-namestring java) "-cp"
                  (concatenate 'string (uiop:native-namestring jar) separator classpath)
                  "org.armedbear.lisp.Main" "--noinit" "--batch"))))
    (java:java-exception () nil))
  #-(or sbcl ccl ecl abcl) nil)

(defun fresh-image-command ()
  "Return a fresh list of strings for starting this Lisp without user
initialization. Append evaluation or load arguments directly. Return NIL
when no safe launcher is known, including an embedded SBCL application."
  (mapcar #'copy-seq (%image-command)))
