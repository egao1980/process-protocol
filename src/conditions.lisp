(in-package #:process-protocol)

(define-condition process-error (error)
  ((message :initarg :message :reader process-error-message :initform nil)
   (command :initarg :command :reader process-error-command :initform nil
            :documentation "The command that failed, as given to RUN / LAUNCH (or NIL).")
   (cause :initarg :cause :reader process-error-cause :initform nil
          :documentation "The underlying condition when a backend wraps one (or NIL)."))
  (:report (lambda (c s)
             (format s "process error~@[: ~a~]~@[ (~a)~]"
                     (process-error-message c)
                     (and (null (process-error-message c))
                          (process-error-cause c))))))

(defun %command-program (command)
  "The program name of COMMAND (a list's first element; for a string, its first
word) for condition reports. Arguments are left out: they may hold tokens
(egao1980/process-protocol#29). The full command stays in the COMMAND slot."
  (let ((program (if (consp command) (first command) command)))
    (when program
      (let ((text (princ-to-string program)))
        (if (consp command)
            text
            (subseq text 0 (or (position-if (lambda (ch) (member ch '(#\Space #\Tab #\Newline)))
                                            text)
                               (length text))))))))

(define-condition process-timeout-error (process-error)
  ((timeout :initarg :timeout :reader process-timeout-error-timeout :initform nil
            :documentation "The timeout in seconds that expired.")
   (process :initarg :process :reader process-timeout-error-process :initform nil
            :documentation "The PROCESS-HANDLE of the child that did not finish in time."))
  (:documentation "TIMEOUT seconds passed before the child exited (BACKEND-RUN, PROCESS-WAIT).
Backends establish a CONTINUE restart that waits another TIMEOUT seconds.
BACKEND-RUN kills the child when control leaves it without that restart.")
  (:report (lambda (c s)
             (format s "process timed out after ~a s~@[: ~a~]"
                     (process-timeout-error-timeout c)
                     (%command-program (process-error-command c))))))

(define-condition process-signal-error (process-error)
  ((signum :initarg :signum :reader process-signal-error-signum :initform nil))
  (:report (lambda (c s)
             (format s "process signal error~@[: ~a~]" (process-error-message c)))))

(define-condition process-group-error (process-error)
  ((process :initarg :process :reader process-group-error-process :initform nil
            :documentation "The PROCESS-HANDLE involved, or NIL when the launch was refused."))
  (:documentation "A process-group request cannot be honoured: KILL :TREE T on a handle
not launched with :PROCESS-GROUP T (backends offer a CONTINUE restart that kills
the direct child only), or :PROCESS-GROUP T on a backend / platform / option
combination that cannot start the child in its own group.")
  (:report (lambda (c s)
             (format s "process group error~@[: ~a~]~@[ (~a)~]"
                     (or (process-error-message c)
                         "the process does not lead its own process group")
                     (%command-program (process-error-command c))))))

(define-condition process-not-supported (process-error)
  ()
  (:documentation "The backend cannot deliver a child-signal request (an
explicit signal to a backend without PROCESS-SEND-SIGNAL, or unsupported
targeting on the platform). Reports use the fixed MESSAGE and never include
the handle or command arguments."))

(define-condition environment-unsupported-error (process-error)
  ((name :initarg :name :reader environment-unsupported-error-name :initform nil
         :documentation "The variable asked for.")
   (operation :initarg :operation :reader environment-unsupported-error-operation
              :initform nil :documentation ":READ, :SET or :UNSET.")
   (reason :initarg :reason :reader environment-unsupported-error-reason :initform nil
           :documentation "Why, when the Lisp tried (ABCL: what each layer said)."))
  (:documentation "This Lisp cannot read or change its own environment (an
unknown Lisp; ABCL when neither the native nor the Java layer could be
changed). ENVIRONMENT-VARIABLE / (SETF
ENVIRONMENT-VARIABLE) / UNSET-ENVIRONMENT-VARIABLE signal it instead of
pretending.")
  (:report (lambda (c s)
             (let ((name (environment-unsupported-error-name c)))
               (format s "this Lisp cannot ~(~a~) ~:[its environment~;~:*environment variable ~s~]~@[: ~a~]"
                       (environment-unsupported-error-operation c)
                       name
                       (environment-unsupported-error-reason c))))))
