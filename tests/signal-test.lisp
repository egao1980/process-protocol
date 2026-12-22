(in-package #:process-protocol/tests)

(deftest valid-signals-include-int-term
  (let ((names (process-protocol:valid-signals)))
    (ok (member :int names))
    (ok (member :term names))
    (ok (integerp (process-protocol:signal-number :int)))
    (ok (integerp (process-protocol:signal-number :sigterm)))
    (ok (eq :int (process-protocol:signal-name (process-protocol:signal-number :int))))))

;;; #18: numbers on every Lisp, from the image or the OS table.
(deftest signal-numbers-match-os
  (unless (or (find :win32 *features*) (find :windows *features*))
    (flet ((n (name) (process-protocol:signal-number name)))
      (ok (eql 1 (n :hup)))
      (ok (eql 2 (n :int)))
      (ok (eql 9 (n :kill)))
      (ok (eql 15 (n :term)))
      (cond
        ((find :linux *features*)
         (ok (eql 10 (n :usr1)))
         (ok (eql 17 (n :chld))))
        ((or (find :darwin *features*) (find :freebsd *features*))
         (ok (eql 30 (n :usr1)))
         (ok (eql 20 (n :chld))))))))

;;; #27: job control and the rest of POSIX.
(deftest job-control-names
  (unless (or (find :win32 *features*) (find :windows *features*))
    (let ((names (process-protocol:valid-signals)))
      (dolist (name '(:ttin :ttou :tstp :winch :urg :xcpu :xfsz :vtalrm :prof
                      :sys :bus :io))
        (ok (member name names) (format nil "~S named" name))))
    (flet ((n (name) (process-protocol:signal-number name)))
      (ok (eql 21 (n :ttin)))
      (ok (eql 22 (n :ttou)))
      (ok (eql 22 (n :sigttou)))
      (ok (eql (n :io) (n :poll)))
      (ok (eql (n :abrt) (n :sigiot)))
      (cond
        ((find :linux *features*)
         (ok (eql 28 (n :winch)))
         (ok (eql 29 (n :io)))
         (ok (eql 31 (n :sys))))
        ((or (find :darwin *features*) (find :freebsd *features*))
         (ok (eql 28 (n :winch)))
         (ok (eql 23 (n :io)))
         (ok (eql 12 (n :sys))))))))

(deftest names-round-trip
  (dolist (name (process-protocol:valid-signals))
    (let ((back (process-protocol:signal-name (process-protocol:signal-number name))))
      (ok (eql (process-protocol:signal-number back)
               (process-protocol:signal-number name))
          (format nil "~S round-trips" name)))))

(defun perl-signal-disposition (signal)
  "What a perl child sees for SIGNAL (\"IGNORE\" when inherited ignored), or NIL."
  (ignore-errors
    (string-trim '(#\Space #\Newline #\Return)
                 (uiop:run-program
                  (list "perl" "-e" (format nil "print defined $SIG{~A} ? $SIG{~A} : q(DEFAULT)"
                                            signal signal))
                  :output :string))))

(deftest ttou-ignore-reaches-child
  (cond
    ((or (find :win32 *features*) (find :windows *features*)
         (not (process-protocol:signals-supported-p)))
     (skip "no native signals"))
    ((null (perl-signal-disposition "TTOU"))
     (skip "no perl"))
    (t
     (let ((previous (process-protocol:get-signal :ttou)))
       (unwind-protect
            (progn
              (process-protocol:set-signal :ttou :ignore)
              (ok (eq :ignore (process-protocol:get-signal :ttou)))
              (ok (equal "IGNORE" (perl-signal-disposition "TTOU"))))
         (process-protocol:set-signal :ttou previous))
       (ok (eq previous (process-protocol:get-signal :ttou)))
       (ok (not (equal "IGNORE" (perl-signal-disposition "TTOU"))))))))

(defun catchable-signal ()
  "First of the usual names this image lets us catch, or NIL.
   Lisps reserve some (ECL, CCL: USR1 and USR2)."
  (dolist (name '(:usr1 :usr2 :hup :alrm :term))
    (when (member name (process-protocol:valid-signals))
      (handler-case
          (progn (process-protocol:set-signal name (lambda (n) n))
            (process-protocol:set-signal name :default)
            (return name))
        (process-protocol:process-signal-error () nil)))))

(deftest unknown-signal
  (ok (signals (process-protocol:signal-number :not-a-signal)
               'process-protocol:process-signal-error)))

(deftest signal-number-refuses-unknown-numbers
  (ok (signals (process-protocol:signal-number 0)
               'process-protocol:process-signal-error))
  (ok (signals (process-protocol:signal-number -1)
               'process-protocol:process-signal-error))
  (ok (signals (process-protocol:signal-number 999999)
               'process-protocol:process-signal-error))
  (let ((int (process-protocol:signal-number :int))
        (got nil))
    (ok (eql int (process-protocol:signal-number int)))
    (handler-bind ((process-protocol:process-signal-error
                     (lambda (c) (use-value int c))))
      (setf got (process-protocol:signal-number 999999)))
    (ok (eql int got)
        "an unknown number offers use-value like an unknown keyword")))

(deftest cannot-catch-kill
  (when (member :kill (process-protocol:valid-signals))
    (ok (signals (process-protocol:set-signal :kill :ignore)
                 'process-protocol:process-signal-error))))

(deftest set-get-ignore
  (if (not (process-protocol:signals-supported-p))
      (skip "no signal handlers on this Lisp")
      (unwind-protect
           (progn
             (process-protocol:set-signal :term :ignore)
             (ok (eq :ignore (process-protocol:get-signal :term))))
        (process-protocol:set-signal :term :default))))

(deftest windows-crt-names
  (when (or (find :win32 *features*) (find :windows *features*))
    (ok (member :break (process-protocol:valid-signals)))
    (ok (member :abrt (process-protocol:valid-signals)))))

(deftest raise-caught
  ;; Windows: TERM is the portable CRT signal; Unix: the first catchable one.
  (let ((name (if (or (find :win32 *features*) (find :windows *features*))
                  :term
                  (and (process-protocol:signals-supported-p) (catchable-signal))))
        (seen nil))
    (if (null name)
        (skip "no signal handlers on this Lisp")
        (unwind-protect
             (progn
               (process-protocol:set-signal name (lambda (signo)
                                                   (setf seen signo)))
               (process-protocol:raise-signal name)
               (loop repeat 40 until seen do (sleep 0.05))
               (ok (eql seen (process-protocol:signal-number name))))
          (process-protocol:set-signal name :default)))))

(deftest ignore-then-raise
  (let ((name (and (process-protocol:signals-supported-p)
                   (not (or (find :win32 *features*) (find :windows *features*)))
                   (catchable-signal))))
    (if (null name)
        (skip "no native signal handlers on this Lisp")
        (unwind-protect
             (progn
               (process-protocol:set-signal name :ignore)
               (ok (process-protocol:raise-signal name))
               (sleep 0.1)
               (ok (eq :ignore (process-protocol:get-signal name))))
          (process-protocol:set-signal name :default)))))

(deftest reserved-signal-is-a-signal-error
  ;; Whatever a Lisp keeps for itself is refused with PROCESS-SIGNAL-ERROR.
  (when (process-protocol:signals-supported-p)
    (dolist (name '(:usr1 :usr2))
      (when (member name (process-protocol:valid-signals))
        (handler-case
            (progn (process-protocol:set-signal name (lambda (n) n))
              (process-protocol:set-signal name :default)
              (pass (format nil "~S catchable" name)))
          (process-protocol:process-signal-error (e)
            (ok (eq :default (process-protocol:get-signal name)))
            (ok (process-protocol:process-signal-error-signum e))))))))

;;; 0.4.2 (#12): a rejected native install is not recorded.
(deftest failed-install-keeps-previous-handler
  (when (and (process-protocol:signals-supported-p)
             (not (or (find :win32 *features*) (find :windows *features*))))
    (dolist (bad (list -1 0 100000 (ash 1 64)))
      (dolist (handler (list :ignore #'identity))
        (ok (signals (process-protocol:set-signal bad handler)
                     'process-protocol:process-signal-error))
        (ok (eq :default (process-protocol:get-signal bad)))))))

(deftest numeric-signal-preserves-handler
  (when (process-protocol:signals-supported-p)
    (let* ((number (process-protocol:signal-number :term))
           (previous (process-protocol:get-signal number)))
      (unwind-protect
           (progn
             (process-protocol:set-signal number :ignore)
             (ok (eq :ignore (process-protocol:get-signal :term)))
             (ok (signals (process-protocol:set-signal number :invalid)
                          'process-protocol:process-signal-error))
             (ok (eq :ignore (process-protocol:get-signal number))))
        (process-protocol:set-signal number previous)))))

(deftest unsupported-lisp-refuses-install
  (unless (process-protocol:signals-supported-p)
    (ok (signals (process-protocol:set-signal :term :ignore)
                 'process-protocol:process-signal-error))))
