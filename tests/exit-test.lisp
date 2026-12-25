(in-package #:process-protocol/tests)

;;; #23: exit hooks and the portable user interrupt (Ctrl-C).
;;; In-process tests check the registry; child tests start a fresh Lisp of
;;; this implementation, load process-protocol from this checkout and check
;;; what it leaves in a marker file.

(defparameter *child-timeout* 180
  "Seconds a child Lisp may run (ECL and ABCL may compile on a cold cache).")

(defun %native-file (pathname)
  "Native namestring of PATHNAME when it names an existing file, else NIL."
  (let ((p (and pathname (ignore-errors (probe-file pathname)))))
    (and p (not (uiop:directory-pathname-p p)) (uiop:native-namestring p))))

(defun %absolute-file (name)
  "NAME (a string) when it is an absolute path to an existing file, else NIL."
  (and (stringp name)
       (uiop:absolute-pathname-p (uiop:parse-native-namestring name))
       (%native-file (uiop:parse-native-namestring name))))

(defun %child-lisp-command (script)
  "argv that runs SCRIPT in a fresh Lisp of this implementation, with no
   init files and no debugger. → argv, or (values NIL reason)."
  (declare (ignorable script))
  #+sbcl
  (let ((runtime (%native-file sb-ext:*runtime-pathname*))
        (core (%native-file sb-ext:*core-pathname*)))
    (if (and runtime core)
        (list runtime "--core" core "--noinform" "--no-sysinit" "--no-userinit"
              "--disable-debugger" "--load" script)
        (values nil "SBCL runtime or core not found")))
  #+ccl
  (let ((kernel (%absolute-file (first ccl:*command-line-argument-list*)))
        (image (%native-file ccl:*heap-image-name*)))
    (if (and kernel image)
        (list kernel "--image-name" image "--no-init" "--quiet" "--batch"
              "--load" script)
        (values nil "CCL kernel (absolute argv[0]) or heap image not found")))
  #+ecl
  (let ((ecl (%absolute-file (si:argv 0))))
    (if ecl
        (list ecl "--norc" "--load" script)
        (values nil "ECL executable (absolute argv[0]) not found")))
  #+abcl
  (let* ((home (java:jstatic "getProperty" "java.lang.System" "java.home"))
         (classpath (java:jstatic "getProperty" "java.lang.System" "java.class.path"))
         (java (or (%native-file (merge-pathnames "bin/java" (uiop:ensure-directory-pathname home)))
                   (%native-file (merge-pathnames "bin/java.exe" (uiop:ensure-directory-pathname home))))))
    (if (and java (plusp (length classpath)))
        (list java "-cp" classpath "org.armedbear.lisp.Main"
              "--noinit" "--noinform" "--batch" "--load" script)
        (values nil "JVM or ABCL class path not found")))
  ;; Miser: the child gets this image's module directories, where REQUIRE
  ;; finds ASDF.
  #+miser
  (let ((miser (%native-file (miser-sys:executable-pathname))))
    (if miser
        (list miser "-e" (with-standard-io-syntax
                             (format nil "(setf miser-ext:*module-directories* '~S)"
                                     miser-ext:*module-directories*))
              "-l" script)
        (values nil "Miser executable not found")))
  #-(or sbcl ccl ecl abcl miser)
  (values nil (format nil "no child launcher for ~A" (lisp-implementation-type))))

(defun %asd-file ()
  (uiop:native-namestring
   (asdf:system-source-file (asdf:find-system "process-protocol"))))

(defun %child-registry ()
  "(:source-registry …) for a child: this checkout and the directories of
   process-protocol's dependencies in this image."
  `(:source-registry
    (:directory ,(uiop:native-namestring (uiop:pathname-directory-pathname (%asd-file))))
    ,@(loop for name in '("concurrency-protocol" #+miser "miser-thread")
            for system = (asdf:find-system name nil)
            when system
              collect `(:directory ,(uiop:native-namestring
                                     (asdf:system-source-directory system))))
    :ignore-inherited-configuration))

(defun %scratch-directory ()
  (let ((dir (uiop:ensure-directory-pathname
              (merge-pathnames
               (format nil "process-protocol-exit-~36R-~36R"
                       (get-universal-time) (random (expt 36 6) (make-random-state t)))
               (uiop:temporary-directory)))))
    (ensure-directories-exist dir)
    dir))

(defun %lines (pathname)
  "The lines of PATHNAME, or NIL when it does not exist."
  (when (probe-file pathname)
    (with-open-file (in pathname :external-format :utf-8)
      (loop for line = (read-line in nil nil)
            while line
            collect (string-right-trim '(#\Return) line)))))

(defun %run-child (body)
  "Run BODY (a string of forms read in CL-USER) in a child Lisp that first
   loads process-protocol from this checkout. CL-USER::MARK appends a line
   to the marker file.
   → (values exit-code marker-lines output), or (values NIL reason) when no
   child Lisp can be started. A child past *CHILD-TIMEOUT* is killed and
   reported as exit code :TIMEOUT."
  (let ((dir (%scratch-directory)))
    (unwind-protect
         (let* ((script (merge-pathnames "child.lisp" dir))
                (marker (merge-pathnames "marker.txt" dir))
                (log (merge-pathnames "child.log" dir)))
           (multiple-value-bind (argv reason)
               (%child-lisp-command (uiop:native-namestring script))
             (unless argv
               (return-from %run-child (values nil reason)))
             (with-open-file (out script :direction :output :if-exists :supersede
                                         :external-format :utf-8)
               (let ((*package* (find-package "CL-USER")))
                 (format out "(require :asdf)~%")
                 (format out "(asdf:initialize-source-registry '~S)~%" (%child-registry))
                 (format out "(let ((*compile-verbose* nil) (*load-verbose* nil) (*compile-print* nil)) (asdf:load-system \"process-protocol\"))~%")
                 (format out "(defun cl-user::mark (x) (with-open-file (s (uiop:parse-native-namestring ~S) :direction :output :if-exists :append :if-does-not-exist :create) (format s \"~~A~~%\" x)))~%"
                         (uiop:native-namestring marker))
                 (write-string body out)
                 (format out "~%(uiop:quit 99)~%")))
             (let* ((process (uiop:launch-program argv :input nil
                                                       :output log :if-output-exists :supersede
                                                       :error-output :output))
                    (deadline (+ (get-internal-real-time)
                                 (* *child-timeout* internal-time-units-per-second)))
                    (code (loop
                            (unless (uiop:process-alive-p process)
                              (return (uiop:wait-process process)))
                            (when (> (get-internal-real-time) deadline)
                              (ignore-errors (uiop:terminate-process process :urgent t))
                              (ignore-errors (uiop:wait-process process))
                              (return :timeout))
                            (sleep 0.1))))
               (values code (%lines marker)
                       (let ((lines (%lines log)))
                         (format nil "~{~A~^~%~}" (last lines 30)))))))
      (ignore-errors (uiop:delete-directory-tree dir :validate t :if-does-not-exist :ignore)))))

(defmacro with-child ((code lines output) body &body forms)
  "Run BODY in a child Lisp; FORMS see CODE, LINES and OUTPUT. No child Lisp:
   SKIP with the reason."
  `(multiple-value-bind (,code ,lines ,output) (%run-child ,body)
     (if (null ,code)
         (skip (format nil "no child Lisp: ~A" ,lines))
         (progn ,@forms))))

(defun %known-lisp-p ()
  (or (find :sbcl *features*) (find :ccl *features*)
      (find :ecl *features*) (find :abcl *features*)))

;;; ------------------------------------------------------------------
;;; Exit hooks: the registry

(deftest exit-hooks-supported-on-known-lisps
  (if (or (%known-lisp-p) (find :miser *features*))
      (ok (process-protocol:exit-hooks-supported-p))
      (skip "not SBCL, CCL, ECL, ABCL or Miser")))

(deftest add-and-remove-exit-hook
  (let ((a (lambda () :a))
        (b (lambda () :b)))
    (unwind-protect
         (progn
           (ok (eq a (process-protocol:add-exit-hook a)) "returns the hook")
           (ok (eq b (process-protocol:add-exit-hook b)))
           (let ((hooks (process-protocol:exit-hooks)))
             (ok (member a hooks))
             (ok (member b hooks))
             (ok (< (position b hooks) (position a hooks)) "newest first"))
           (ok (eq t (process-protocol:remove-exit-hook a)) "T when it was there")
           (ng (member a (process-protocol:exit-hooks)))
           (ok (member b (process-protocol:exit-hooks)) "others stay")
           (ok (null (process-protocol:remove-exit-hook a)) "NIL when it was not"))
      (process-protocol:remove-exit-hook a)
      (process-protocol:remove-exit-hook b))))

(deftest add-exit-hook-is-idempotent
  (let ((a (lambda () :a))
        (b (lambda () :b)))
    (unwind-protect
         (progn
           (process-protocol:add-exit-hook a)
           (process-protocol:add-exit-hook b)
           (process-protocol:add-exit-hook a)
           (let ((hooks (process-protocol:exit-hooks)))
             (ok (= 1 (count a hooks)) "one entry for the same function")
             (ok (< (position b hooks) (position a hooks))
                 "adding again keeps the first position"))
           (process-protocol:remove-exit-hook a)
           (ng (member a (process-protocol:exit-hooks)) "one remove takes it out"))
      (process-protocol:remove-exit-hook a)
      (process-protocol:remove-exit-hook b))))

(deftest exit-hooks-concurrent-add-and-remove
  ;; #26: threads adding and removing distinct hooks at once lose none.
  (when (process-protocol:exit-hooks-supported-p)
    (let* ((threads 8) (per 200)
           (hooks (loop repeat threads
                        collect (loop for i below per collect (let ((i i)) (lambda () i)))))
           (before (process-protocol:exit-hooks)))
      (unwind-protect
           (let ((workers
                   (loop for mine in hooks
                         collect (let ((mine mine))
                                   (concurrency-protocol:make-thread
                                    (lambda ()
                                      (dolist (h mine) (process-protocol:add-exit-hook h))
                                      (loop for h in mine for i from 0
                                            when (oddp i) do (process-protocol:remove-exit-hook h)))
                                    :name "exit-hook-worker")))))
             (mapc #'concurrency-protocol:join-thread workers)
             (let ((now (process-protocol:exit-hooks))
                   (kept (loop for mine in hooks
                               append (loop for h in mine for i from 0 when (evenp i) collect h))))
               (ok (= (+ (length before) (length kept)) (length now))
                   "exactly the hooks kept, no lost add or remove")
               (ok (every (lambda (h) (member h now)) kept))
               (ok (every (lambda (h) (member h now)) before) "earlier hooks stay")))
        (dolist (mine hooks)
          (dolist (h mine) (process-protocol:remove-exit-hook h)))))))

(deftest exit-hooks-returns-a-fresh-list
  (let ((a (lambda () :a)))
    (unwind-protect
         (progn
           (process-protocol:add-exit-hook a)
           (let ((hooks (process-protocol:exit-hooks)))
             (setf (car (member a hooks)) :clobbered)
             (ok (member a (process-protocol:exit-hooks))
                 "changing the result does not change the registry")))
      (process-protocol:remove-exit-hook a))))

(deftest exit-hook-symbol-designator
  (unwind-protect
       (progn
         (ok (eq 'exit-hook-symbol-designator
                 (process-protocol:add-exit-hook 'exit-hook-symbol-designator)))
         (ok (member 'exit-hook-symbol-designator (process-protocol:exit-hooks))))
    (process-protocol:remove-exit-hook 'exit-hook-symbol-designator)))

(deftest add-exit-hook-type-error
  (ok (signals (process-protocol:add-exit-hook 42) 'type-error))
  (ok (signals (process-protocol:add-exit-hook "not a function") 'type-error)))

;;; ------------------------------------------------------------------
;;; Exit hooks: run at exit (child Lisp)

(deftest exit-hooks-run-at-quit
  (with-child (code lines output)
      "(process-protocol:add-exit-hook (lambda () (mark \"a\")))
(process-protocol:add-exit-hook (lambda () (mark \"b\") (error \"hook b fails\")))
(defun cl-user::hook-c () (mark \"c\"))
(process-protocol:add-exit-hook 'cl-user::hook-c)
(process-protocol:add-exit-hook 'cl-user::hook-c)
(let ((d (lambda () (mark \"d\"))))
  (process-protocol:add-exit-hook d)
  (process-protocol:remove-exit-hook d))
(mark \"quit\")
(uiop:quit 3)"
    (ok (eql 3 code) (format nil "the exit code is the one passed to quit (got ~S)~%~A" code output))
    (ok (equal '("quit" "c" "b" "a") lines)
        (format nil "newest first, once each; an error in b does not stop a; removed d does not run (got ~S)~%~A"
                lines output))))

(deftest exit-hooks-not-run-before-exit
  (with-child (code lines output)
      "(process-protocol:add-exit-hook (lambda () (mark \"hook\")))
(mark \"alive\")
(uiop:quit 0)"
    (ok (eql 0 code) (format nil "exit code ~S~%~A" code output))
    (ok (equal '("alive" "hook") lines)
        (format nil "the hook runs at exit, not when added (got ~S)~%~A" lines output))))

;;; ------------------------------------------------------------------
;;; User interrupt (Ctrl-C)

(deftest user-interrupt-supported-on-known-lisps
  #+miser
  (ng (process-protocol:user-interrupt-supported-p)
      "Miser: Ctrl-C is caught, but no CONTINUE while the handlers run")
  #-miser
  (if (%known-lisp-p)
      (ok (process-protocol:user-interrupt-supported-p))
      (skip "not SBCL, CCL, ECL or ABCL")))

(deftest user-interrupt-is-a-condition-type
  (ok (subtypep 'process-protocol:user-interrupt 'condition))
  (ng (typep (make-condition 'simple-error :format-control "x")
             'process-protocol:user-interrupt)
      "an ordinary error is not a user interrupt"))

(defun %windows-skip-p ()
  (process-protocol:windows-p))

(deftest sigint-signals-user-interrupt
  (if (%windows-skip-p)
      (skip "SIGINT is not an OS signal on Windows")
      (with-child (code lines output)
          "(mark (handler-case
           (progn (process-protocol:raise-signal :int)
                  (loop repeat 100 do (sleep 0.05))
                  \"not signalled\")
         (process-protocol:user-interrupt (c)
           (if (typep c 'process-protocol:user-interrupt) \"caught\" \"wrong type\"))))
(uiop:quit 0)"
        (ok (eql 0 code) (format nil "exit code ~S~%~A" code output))
        (ok (equal '("caught") lines)
            (format nil "handler-case on USER-INTERRUPT catches SIGINT (got ~S)~%~A" lines output)))))

(deftest user-interrupt-continue-resumes
  (if (%windows-skip-p)
      (skip "SIGINT is not an OS signal on Windows")
      (with-child (code lines output)
          "(let ((seen 0))
  (handler-bind ((process-protocol:user-interrupt
                   (lambda (c)
                     (incf seen)
                     (let ((r (find-restart 'continue c)))
                       (mark (if r \"continue\" \"no continue restart\"))
                       (when r (invoke-restart r))))))
    (process-protocol:raise-signal :int)
    (loop repeat 20 do (sleep 0.05))
    (mark (format nil \"resumed ~D\" seen))))
(uiop:quit 0)"
        #-miser
        (ok (eql 0 code) (format nil "exit code ~S~%~A" code output))
        #-miser
        (ok (equal '("continue" "resumed 1") lines)
            (format nil "CONTINUE resumes the interrupted code (got ~S)~%~A" lines output))
        ;; Miser signals INTERACTIVE-INTERRUPT before it offers CONTINUE.
        #+miser
        (ok (equal '("no continue restart") lines)
            (format nil "Miser: no CONTINUE in the handler (got ~S)~%~A" lines output)))))
