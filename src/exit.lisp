(in-package #:process-protocol)

;;; #23: exit hooks and the portable user interrupt (Ctrl-C).
;;; One process-protocol list, run by one native entry per Lisp:
;;; SBCL sb-ext:*exit-hooks*, CCL ccl:*lisp-cleanup-functions*,
;;; ECL si:*exit-hooks* (function objects only), ABCL one JVM shutdown hook.
;;; Not thread-safe for concurrent add/remove (no locks in this system).

(defvar *exit-hooks* '()
  "Registered exit hooks, newest first.")

(defvar *exit-hooks-lock* (concurrency-protocol:make-lock :name "process-protocol exit hooks")
  "Guards every change to *EXIT-HOOKS* (#26). A DEFVAR so a reload keeps it.")

(defun exit-hooks-supported-p ()
  "T when exit hooks run at a normal exit in this Lisp: SBCL, CCL, ECL, ABCL, Miser."
  #+(or sbcl ccl ecl abcl miser) t
  #-(or sbcl ccl ecl abcl miser) nil)

(defun add-exit-hook (hook)
  "Run HOOK (a function or non-NIL symbol, called with no arguments) once at a
   normal exit. Newest first; adding an EQL hook again keeps its place.
   -> HOOK. A bad designator is a TYPE-ERROR; no support is a PROCESS-ERROR."
  (check-type hook (or function (and symbol (not null))))
  #-(or sbcl ccl ecl abcl miser)
  (error 'process-error
         :message (format nil "exit hooks are not supported on ~A"
                          (lisp-implementation-type)))
  (concurrency-protocol:with-lock (*exit-hooks-lock*)
    (unless (member hook *exit-hooks* :test #'eql)
      (push hook *exit-hooks*)))
  hook)

(defun remove-exit-hook (hook)
  "Take HOOK out of the exit hooks. -> T if it was registered, else NIL."
  (concurrency-protocol:with-lock (*exit-hooks-lock*)
    (when (member hook *exit-hooks* :test #'eql)
      (setf *exit-hooks* (remove hook *exit-hooks* :test #'eql))
      t)))

(defun exit-hooks ()
  "A fresh list of the exit hooks, in run order (newest first)."
  (concurrency-protocol:with-lock (*exit-hooks-lock*)
    (copy-list *exit-hooks*)))

(defun %report-hook-failure (hook condition)
  (ignore-errors
   (let ((*print-pretty* nil)
         (*print-length* 5)
         (*print-level* 3))
     (format *error-output* "~&;; exit hook ~S failed: ~A~%" hook
             (substitute #\Space #\Newline (princ-to-string condition))))
   (finish-output *error-output*)))

(defun %run-exit-hooks ()
  "Run the exit hooks once. A SERIOUS-CONDITION in a hook is one line on
   *ERROR-OUTPUT*; the others still run. Hooks added meanwhile are dropped."
  (let ((hooks (concurrency-protocol:with-lock (*exit-hooks-lock*)
                 (shiftf *exit-hooks* '()))))
    (dolist (hook hooks)
      (handler-case (funcall hook)
        (serious-condition (c) (%report-hook-failure hook c))))))

(defvar *exit-entry* (lambda () (%run-exit-hooks))
  "The one native exit entry. A DEFVAR so a reload finds the same object.")

#+abcl
(defvar *abcl-shutdown-thread* nil)

(defun %install-exit-entry ()
  #+sbcl (pushnew *exit-entry* sb-ext:*exit-hooks*)
  #+ccl (pushnew *exit-entry* ccl:*lisp-cleanup-functions*)
  #+ecl (pushnew *exit-entry* si:*exit-hooks*)
  #+miser (pushnew *exit-entry* miser-sys:*exit-hooks*)
  #+abcl
  (unless *abcl-shutdown-thread*
    (let ((thread (java:jnew "java.lang.Thread"
                             (java:jinterface-implementation
                              "java.lang.Runnable" "run" *exit-entry*))))
      (java:jcall "addShutdownHook" (java:jstatic "getRuntime" "java.lang.Runtime")
                  thread)
      (setf *abcl-shutdown-thread* thread)))
  nil)

;;; User interrupt

#-(or sbcl ccl ecl miser)
(define-condition %user-interrupt (serious-condition) ()
  (:report "Interactive interrupt (SIGINT)"))

(deftype user-interrupt ()
  "The condition type Ctrl-C (SIGINT) signals in the main thread, with a
   CONTINUE restart that resumes the interrupted code. Miser: its
   INTERACTIVE-INTERRUPT, signalled before Miser offers CONTINUE, so a handler
   can unwind but not resume (USER-INTERRUPT-SUPPORTED-P is NIL there)."
  #+sbcl 'sb-sys:interactive-interrupt
  #+ccl 'ccl:interrupt-signal-condition
  #+ecl 'ext:interactive-interrupt
  #+miser 'miser-sys:interactive-interrupt
  ;; (or ...): ABCL 1.9.3 SUBTYPEP is wrong for a DEFTYPE naming a class.
  #-(or sbcl ccl ecl miser) '(or %user-interrupt))

(defun user-interrupt-supported-p ()
  "T when Ctrl-C signals USER-INTERRUPT in this Lisp: SBCL, CCL, ECL, ABCL."
  #+(or sbcl ccl ecl abcl) t
  #-(or sbcl ccl ecl abcl) nil)

#+abcl
(defvar *abcl-load-thread* (threads:current-thread)
  "Fallback main thread: the thread that loaded this system.")

#+(or sbcl abcl)
(defun %main-thread ()
  #+sbcl (sb-thread:main-thread)
  #+abcl (or (find "interpreter" (threads:mapcar-threads #'identity)
                   :key #'threads:thread-name :test #'equal)
             *abcl-load-thread*))

#+(or sbcl abcl)
(defun %deliver-user-interrupt ()
  "Runs in the main thread: signal the interrupt inside CONTINUE."
  ;; ABCL: clear the Java interrupt flag first, or handler I/O fails.
  #+abcl (java:jstatic "interrupted" "java.lang.Thread")
  (#+sbcl sb-sys:with-interrupts #-sbcl progn
   (let ((c (make-condition #+sbcl 'sb-sys:interactive-interrupt
                            #-sbcl '%user-interrupt)))
     (restart-case
         (progn
           (signal c)
           ;; Unhandled: what the Lisp did before.
           #+sbcl (invoke-debugger c)
           #+abcl (ext:quit :status 130))
       (continue ()
         :report "Resume the interrupted code."
         nil)))))

#+(or sbcl abcl)
(defun %sigint->user-interrupt (signo)
  "SIGINT handler: hop to the main thread (the signal lands on any thread)."
  (declare (ignore signo))
  (let ((main (%main-thread)))
    (when main
      (handler-case
          (#+sbcl sb-thread:interrupt-thread #+abcl threads:interrupt-thread
           main #'%deliver-user-interrupt)
        ;; Main thread gone (exiting): drop the interrupt.
        (error () nil)))))

#+ccl
(defvar *ccl-previous-break-hook* nil)

#+ccl
(defun %ccl-break-hook (condition hook)
  "CCL calls this inside the break's CONTINUE restart."
  (declare (ignore hook))
  (when (typep condition 'ccl:interrupt-signal-condition)
    (signal condition))
  (let ((previous *ccl-previous-break-hook*))
    (when previous
      (funcall previous condition previous)))
  nil)

#+ccl
(defvar *ccl-break-entry* (lambda (c h) (%ccl-break-hook c h))
  "Stable break hook object, so a reload does not chain itself.")

(defun %install-user-interrupt ()
  "Install the SIGINT glue (not on Windows). SET-SIGNAL :INT replaces it."
  (unless (%windows-p)
    #+(or sbcl abcl)
    (%native-install (signal-number :int) #'%sigint->user-interrupt)
    #+ccl
    (unless (eq ccl:*break-hook* *ccl-break-entry*)
      (setf *ccl-previous-break-hook* ccl:*break-hook*
            ccl:*break-hook* *ccl-break-entry*)))
  nil)

(%install-exit-entry)
;; A failed install must not stop the system from loading (#26).
(handler-case (%install-user-interrupt)
  (process-signal-error (e)
    (warn "process-protocol: Ctrl-C does not signal USER-INTERRUPT: ~a" e)))
