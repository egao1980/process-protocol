(in-package #:process-protocol)

;;; Python signal — current-process handlers. Child kill stays PROCESS-KILL.
;;; Unix (#18): SBCL enable-interrupt + unix-kill; ECL ext:set-signal-handler
;;; + si:killpid; CCL kernel signal semaphores (wait-for-signal) + a watcher
;;; thread; ABCL sun.misc.Signal. Other Lisps: numbers only.
;;; Windows: in-process dispatch (no enable-interrupt). CRT names only.

(defparameter *signal-aliases*
  '((:sigint . :int) (:sigterm . :term) (:sighup . :hup) (:sigquit . :quit)
    (:sigill . :ill) (:sigtrap . :trap) (:sigabrt . :abrt) (:sigfpe . :fpe)
    (:sigkill . :kill) (:sigsegv . :segv) (:sigpipe . :pipe) (:sigalrm . :alrm)
    (:sigusr1 . :usr1) (:sigusr2 . :usr2) (:sigchld . :chld) (:sigcont . :cont)
    (:sigstop . :stop) (:sigtstp . :tstp) (:sigbreak . :break)
    ;; #27: the rest of POSIX / XSI, plus OS extras.
    (:sigbus . :bus) (:sigsys . :sys) (:sigurg . :urg) (:sigttin . :ttin)
    (:sigttou . :ttou) (:sigio . :io) (:sigxcpu . :xcpu) (:sigxfsz . :xfsz)
    (:sigvtalrm . :vtalrm) (:sigprof . :prof) (:sigwinch . :winch)
    (:sigemt . :emt) (:siginfo . :info) (:sigpwr . :pwr) (:sigstkflt . :stkflt)
    ;; Same number as the canonical name: SIGPOLL = SIGIO, SIGIOT = SIGABRT.
    (:poll . :io) (:sigpoll . :io) (:iot . :abrt) (:sigiot . :abrt)))

(defparameter *windows-signal-numbers*
  '((:int . 2) (:ill . 4) (:fpe . 8) (:segv . 11)
    (:term . 15) (:break . 21) (:abrt . 22)))

;;; #18: used when the image names no number (CCL without its interface
;;; database, other Lisps). Linux: the generic layout (x86, ARM, RISC-V).
(defparameter *linux-signal-numbers*
  '((:hup . 1) (:int . 2) (:quit . 3) (:ill . 4) (:trap . 5) (:abrt . 6)
    (:bus . 7) (:fpe . 8) (:kill . 9) (:usr1 . 10) (:segv . 11) (:usr2 . 12)
    (:pipe . 13) (:alrm . 14) (:term . 15) (:stkflt . 16) (:chld . 17)
    (:cont . 18) (:stop . 19) (:tstp . 20) (:ttin . 21) (:ttou . 22) (:urg . 23)
    (:xcpu . 24) (:xfsz . 25) (:vtalrm . 26) (:prof . 27) (:winch . 28)
    (:io . 29) (:pwr . 30) (:sys . 31)))

;;; Darwin and the BSDs.
(defparameter *bsd-signal-numbers*
  '((:hup . 1) (:int . 2) (:quit . 3) (:ill . 4) (:trap . 5) (:abrt . 6)
    (:emt . 7) (:fpe . 8) (:kill . 9) (:bus . 10) (:segv . 11) (:sys . 12)
    (:pipe . 13) (:alrm . 14) (:term . 15) (:urg . 16) (:stop . 17) (:tstp . 18)
    (:cont . 19) (:chld . 20) (:ttin . 21) (:ttou . 22) (:io . 23) (:xcpu . 24)
    (:xfsz . 25) (:vtalrm . 26) (:prof . 27) (:winch . 28) (:info . 29)
    (:usr1 . 30) (:usr2 . 31)))

(defparameter *uncatchable-signals* '(:kill :stop))

(defvar *signal-handlers* (make-hash-table :test #'eql))
(defvar *signal-table* nil)
(defvar *signal-by-number* nil)

(defun %sbcl-symbol (package name)
  (let ((pkg (find-package package)))
    (and pkg (find-symbol name pkg))))

(defun %sbcl-bound (package name)
  (let ((sym (%sbcl-symbol package name)))
    (when (and sym (boundp sym))
      (symbol-value sym))))

(defun %sbcl-fbound (package name)
  (let ((sym (%sbcl-symbol package name)))
    (when (and sym (fboundp sym))
      sym)))

(defun %sbcl-signal-number (posix-name)
  (or (%sbcl-bound :sb-unix posix-name)
      (%sbcl-bound :sb-posix posix-name)))

(defun %os-signal-number (name)
  (let ((table (cond ((%windows-p) nil)
                     ((find :linux *features*) *linux-signal-numbers*)
                     ((uiop:featurep '(:or :darwin :freebsd :openbsd :netbsd :bsd))
                      *bsd-signal-numbers*))))
    (cdr (assoc name table :test #'eq))))

#+ccl
(defun %ccl-os-constant (posix-name)
  "Value of #$POSIX-NAME from CCL's interface database, or NIL."
  (ignore-errors
    (let ((pkg (find-package (ccl::ftd-interface-package-name ccl::*target-ftd*))))
      (and pkg
           (let ((n (ccl::load-os-constant (intern posix-name pkg))))
             (and (integerp n) n))))))

#+abcl
(defun %jvm-signal (name)
  (java:jnew "sun.misc.Signal" (symbol-name name)))

(defun %native-signal-number (name)
  "The image's own number for keyword NAME, or NIL."
  (let ((posix (format nil "SIG~A" (symbol-name name))))
    (declare (ignorable posix))
    #+sbcl (%sbcl-signal-number posix)
    #+ecl (%sbcl-bound :ext (format nil "+~A+" posix))
    #+ccl (%ccl-os-constant posix)
    #+abcl (ignore-errors (java:jcall "getNumber" (%jvm-signal name)))
    #-(or sbcl ecl ccl abcl) nil))

(defun %canonical-name (name)
  (or (cdr (assoc name *signal-aliases* :test #'eq))
      name))

(defun %build-signal-table ()
  (let ((names '(:hup :int :quit :ill :trap :abrt :fpe :kill :segv :pipe
                 :alrm :term :usr1 :usr2 :chld :cont :stop :tstp :break
                 :ttin :ttou :bus :sys :urg :io :xcpu :xfsz :vtalrm :prof
                 :winch :emt :info :pwr :stkflt))
        (table (make-hash-table :test #'eq))
        (by-number (make-hash-table :test #'eql)))
    (dolist (name names)
      (let ((n (or (%native-signal-number name)
                   (if (%windows-p)
                       (cdr (assoc name *windows-signal-numbers* :test #'eq))
                       (%os-signal-number name)))))
        (when (integerp n)
          (setf (gethash name table) n)
          ;; First name wins a shared number.
          (unless (gethash n by-number)
            (setf (gethash n by-number) name)))))
    (values table by-number)))

(defun %ensure-signal-table ()
  (unless *signal-table*
    (multiple-value-bind (table by-number) (%build-signal-table)
      (setf *signal-table* table
            *signal-by-number* by-number)))
  *signal-table*)

(defun %unknown-signal (value)
  (restart-case
      (error 'process-signal-error
             :signum value
             :message (format nil "unknown signal ~S" value))
    (use-value (replacement)
      :report "Use a replacement signal name or number"
      (signal-number replacement))))

(defun signal-number (name)
  "Keyword or integer → integer signum. An integer must name a known signal
(see VALID-SIGNALS); an unknown keyword or out-of-range number signals
PROCESS-SIGNAL-ERROR with a USE-VALUE restart."
  (etypecase name
    (integer
     (%ensure-signal-table)
     (if (gethash name *signal-by-number*)
         name
         (%unknown-signal name)))
    (keyword
     (let ((canon (%canonical-name name)))
       (or (gethash canon (%ensure-signal-table))
           (%unknown-signal name))))))

(defun signal-name (signum)
  "Integer → keyword, or NIL if unknown."
  (check-type signum integer)
  (%ensure-signal-table)
  (gethash signum *signal-by-number*))

(defun valid-signals ()
  "Keywords this image can name. Always includes :INT and :TERM on Unix and the Windows CRT."
  (sort (loop for name being the hash-keys of (%ensure-signal-table) collect name)
        #'string<))

(defun %windows-p ()
  (or (find :win32 *features*) (find :windows *features*)))

(defun %pid ()
  #+ecl (ext:getpid)
  #+ccl (ccl:external-call "getpid" :int)
  #+miser (miser-sys:getpid)
  #-(or ecl ccl miser)
  (let ((fn (or (%sbcl-fbound :sb-unix "UNIX-GETPID")
                (%sbcl-fbound :sb-posix "GETPID"))))
    (unless fn
      (error 'process-signal-error :message "cannot determine pid"))
    (funcall fn)))

(defun %enable-interrupt (signo handler)
  (let ((fn (%sbcl-fbound :sb-sys "ENABLE-INTERRUPT")))
    (unless fn
      (error 'process-signal-error
             :signum signo
             :message (format nil "signal handlers are not supported on ~A"
                              (lisp-implementation-type))))
    (funcall fn signo (cond
                        ((eq handler :default) :default)
                        ((eq handler :ignore) :ignore)
                        (t (%wrap-handler handler))))))

(defun %check-kill (signo status)
  (unless (eql status 0)
    (error 'process-signal-error
           :signum signo
           :message (format nil "kill(2) of signal ~D failed" signo))))

#+miser
(defun %miser-kill (pid signo)
  "kill(2) through MISER-FFI. → its int result, or -1 without kill."
  (let ((fn (miser-ffi:foreign-symbol-pointer "kill")))
    (if fn
        (miser-ffi:foreign-call fn (miser-ffi:make-foreign-signature :int '(:int :int))
                                pid signo)
        -1)))

(defun %raise (signo)
  #+ecl (%check-kill signo (si:killpid (%pid) signo))
  #+ccl (%check-kill signo (ccl:external-call "kill" :int (%pid) :int signo :int))
  #+abcl (%abcl-raise signo)
  #+miser (%check-kill signo (%miser-kill (%pid) signo))
  #-(or ecl ccl abcl miser)
  (let ((unix-kill (%sbcl-fbound :sb-unix "UNIX-KILL"))
        (posix-kill (%sbcl-fbound :sb-posix "KILL")))
    (cond
      (unix-kill
       (multiple-value-bind (status errno) (funcall unix-kill (%pid) signo)
         ;; SBCL unix-kill: 0 / T = success; NIL + errno = failure.
         (when (null status)
           (error 'process-signal-error
                  :signum signo
                  :message (format nil "unix-kill failed~@[ errno ~A~]" errno)))))
      (posix-kill
       (funcall posix-kill (%pid) signo))
      (t
       (error 'process-signal-error
              :signum signo
              :message "raise-signal not available on this image")))))

(defun %wrap-handler (fn)
  (lambda (signo info context)
    (declare (ignore info context))
    (funcall fn signo)))

;;; ECL: ext:catch-signal refuses what ECL keeps (SIGUSR1 here, its thread
;;; interrupt signal); try it before the handler is stored.
#+ecl
(defun %ecl-install (signo handler)
  (cond
    ((eq handler :default) (ext:catch-signal signo :default))
    ((eq handler :ignore) (ext:catch-signal signo :ignore))
    (t (ext:catch-signal signo t)
       (ext:set-signal-handler signo (lambda () (funcall handler signo))))))

;;; CCL has no handler API. Its kernel posts a semaphore per signal
;;; (wait-for-signal); a watcher thread per signal waits on it and calls the
;;; handler there. :DEFAULT / :IGNORE set SIG_DFL / SIG_IGN; going back to a
;;; function restores the kernel's saved sigaction.
#+ccl
(progn
  (defvar *ccl-kernel-actions* (make-hash-table :test #'eql)
    "signo → foreign copy of the kernel's struct sigaction.")
  (defvar *ccl-watchers* (make-hash-table :test #'eql))
  (defconstant +ccl-sigaction-bytes+ 512
    "More than struct sigaction on any CCL target.")
  (defconstant +einval+ 22)

  (defun %ccl-sigaction (signo new old)
    (ccl:external-call "sigaction" :int signo :address new :address old :int))

  (defun %ccl-dispatch (signo)
    (let ((handler (gethash signo *signal-handlers*)))
      (when (functionp handler)
        (handler-case (funcall handler signo)
          (error (e)
            (warn "signal handler for ~D failed: ~A" signo e))))))

  (defvar *ccl-signal-wait-p* (fboundp 'ccl::%timed-wait-for-signal)
    "T when this CCL has the kernel function %CCL-WAIT-FOR-SIGNAL calls.")
  (defun %ccl-wait-for-signal (signo seconds)
    "Wait up to SECONDS for SIGNO's kernel semaphore. → (values got-it errno).
The one use of a CCL internal (#51): CCL exports no handler API and no wait
on its per-signal semaphores, which are the only safe way to see a signal its
kernel handler took. Guarded by *CCL-SIGNAL-WAIT-P*."
    (ccl::%timed-wait-for-signal signo seconds 0))
  (defun %ccl-ensure-watcher (signo)
    (unless (gethash signo *ccl-watchers*)
      (setf (gethash signo *ccl-watchers*)
            (ccl:process-run-function
             (format nil "signal ~D watcher" signo)
             (lambda ()
               (loop (when (%ccl-wait-for-signal signo 3600)
                       (%ccl-dispatch signo))))))))

  (defun %ccl-install (signo handler)
    (unless *ccl-signal-wait-p*
      (error 'process-signal-error :signum signo
                                   :message "this CCL has no %TIMED-WAIT-FOR-SIGNAL: signal handlers are not supported"))
    (unless (zerop (%ccl-sigaction signo (ccl:%null-ptr) (ccl:%null-ptr)))
      (error "invalid signal number ~D" signo))
    (if (member handler '(:default :ignore))
        ;; SIG_DFL = 0, SIG_IGN = 1 on every Unix.
        (ccl:external-call "signal" :int signo
                                    :address (ccl:%int-to-ptr (if (eq handler :ignore) 1 0))
                                    :address)
        (let ((saved (gethash signo *ccl-kernel-actions*)))
          (if saved
              (%ccl-sigaction signo saved (ccl:%null-ptr))
              (multiple-value-bind (ok err) (%ccl-wait-for-signal signo 0)
                (when (and (not ok) (eql err +einval+))
                  (error "CCL keeps signal ~D for itself" signo))
                (let ((blob (ccl:external-call "calloc" :unsigned-long 1
                                                        :unsigned-long +ccl-sigaction-bytes+
                                                        :address)))
                  (%ccl-sigaction signo (ccl:%null-ptr) blob)
                  (setf (gethash signo *ccl-kernel-actions*) blob))))
          (%ccl-ensure-watcher signo)))))

#+abcl
(progn
  (defun %jvm-signal-for (signo)
    (let ((name (signal-name signo)))
      (unless name
        (error "no JVM name for signal ~D" signo))
      (%jvm-signal name)))

  (defun %abcl-install (signo handler)
    (java:jstatic "handle" "sun.misc.Signal" (%jvm-signal-for signo)
                  (cond
                    ((eq handler :default) (java:jfield "sun.misc.SignalHandler" "SIG_DFL"))
                    ((eq handler :ignore) (java:jfield "sun.misc.SignalHandler" "SIG_IGN"))
                    (t (java:jinterface-implementation
                        "sun.misc.SignalHandler" "handle"
                        (lambda (sig)
                          (declare (ignore sig))
                          (funcall handler signo)))))))

  (defun %abcl-raise (signo)
    ;; The JVM refuses to raise a signal set to SIG_IGN ("Unhandled signal"):
    ;; an ignored signal does nothing, so do nothing.
    (unless (eq :ignore (gethash signo *signal-handlers*))
      (handler-case (java:jstatic "raise" "sun.misc.Signal" (%jvm-signal-for signo))
        (error (e)
          (error 'process-signal-error
                 :signum signo
                 :cause e
                 :message (format nil "cannot raise signal ~D: ~A" signo e)))))))

(defun %native-install (signo handler)
  "Install HANDLER (:DEFAULT, :IGNORE or a function of signum) for SIGNO.
   Any failure is a PROCESS-SIGNAL-ERROR with the cause."
  ;; Guard the C int boundary before any native conversion. SBCL's
  ;; ENABLE-INTERRUPT can silently accept an invalid number on Darwin.
  ;; Query sigaction without reading or changing the disposition, so
  ;; valid signals outside our table of keyword names still work.
  (unless (and (typep signo '(integer 1 #x7fffffff))
               #+(and sbcl unix)
               (let ((null (sb-sys:int-sap 0)))
                 (zerop (sb-alien:alien-funcall
                         (sb-alien:extern-alien "sigaction"
                                                (sb-alien:function sb-alien:int sb-alien:int (* t) (* t)))
                         signo null null))))
    (error 'process-signal-error :signum signo
                                 :message (format nil "invalid signal number ~D" signo)))
  (handler-case
      (progn
        #+ecl (%ecl-install signo handler)
        #+ccl (%ccl-install signo handler)
        #+abcl (%abcl-install signo handler)
        #-(or ecl ccl abcl) (%enable-interrupt signo handler))
    (process-signal-error (e) (error e))
    (error (e)
      (error 'process-signal-error
             :signum signo
             :cause e
             :message (format nil "cannot install a handler for signal ~D: ~A" signo e)))))

(defun signals-supported-p ()
  "T when SET-SIGNAL can install handlers in this image: SBCL, ECL, CCL and
   ABCL on Unix, any Lisp on Windows (in-process). Elsewhere SET-SIGNAL
   signals PROCESS-SIGNAL-ERROR; SIGNAL-NUMBER still works."
  (cond
    ((%windows-p) t)
    #+(or ecl ccl) (t #+ecl t #+ccl *ccl-signal-wait-p*)
    #+abcl (t (and (ignore-errors (java:jclass "sun.misc.Signal")) t))
    (t (and (%sbcl-fbound :sb-sys "ENABLE-INTERRUPT") t))))

(defun set-signal (name handler)
  "Install HANDLER for NAME. HANDLER is :DEFAULT, :IGNORE, or a function of signum.
   :KILL and :STOP cannot be caught."
  (let* ((canon (if (keywordp name) (%canonical-name name) (or (signal-name name) name)))
         (signo (signal-number name)))
    (when (and (keywordp canon) (member canon *uncatchable-signals* :test #'eq))
      (error 'process-signal-error
             :signum canon
             :message (format nil "cannot catch ~S" canon)))
    (unless (or (eq handler :default) (eq handler :ignore) (functionp handler))
      (error 'process-signal-error
             :signum signo
             :message "handler must be :default, :ignore, or a function"))
    ;; 0.4.2 (#12): install first, record after. A rejected install leaves
    ;; the registry as it was. Windows has no native install: record only.
    (unless (%windows-p)
      (%native-install signo handler))
    (setf (gethash signo *signal-handlers*) handler)
    handler))

(defun get-signal (name)
  "Last handler installed via SET-SIGNAL, or :DEFAULT if we never set it.
A numeric NAME is used as given so an arbitrary signum can be queried."
  (let ((signo (if (integerp name) name (signal-number name))))
    (gethash signo *signal-handlers* :default)))

(defun %raise-windows (signo)
  (let ((handler (gethash signo *signal-handlers* :default)))
    (cond
      ((eq handler :ignore) t)
      ((functionp handler)
       (funcall handler signo)
       t)
      (t
       (error 'process-signal-error
              :signum signo
              :message "Windows raise-signal invokes a Lisp handler; :default is not run")))))

(defun raise-signal (name)
  "Send NAME to this process. Unix: OS signal. Windows: in-process handler."
  (let ((signo (signal-number name)))
    (if (%windows-p)
        (%raise-windows signo)
        (%raise signo)))
  t)
