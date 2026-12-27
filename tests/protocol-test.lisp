(in-package #:process-protocol/tests)

(deftest no-backend-signals
  (let ((process-protocol:*process-backend* nil))
    (ok (signals (process-protocol:run '("true"))
                 'process-protocol:process-error))))

;;; A recording backend: the facade forwards the 0.3 keys unchanged.

(defclass recording-backend (process-protocol:process-backend)
  ((calls :initform '() :accessor backend-calls)))

(defmethod process-protocol:backend-run
    ((b recording-backend) command &rest keys
     &key input output error-output error directory env env-mode timeout
       discard-stderr shell external-format process-group output-limit)
  (declare (ignore input output error-output error directory env env-mode timeout
                   discard-stderr shell external-format process-group output-limit))
  (push (cons command keys) (backend-calls b))
  (values 0 (make-array 0 :element-type '(unsigned-byte 8))
          (make-array 0 :element-type '(unsigned-byte 8))
          nil))

(defmethod process-protocol:backend-launch
    ((b recording-backend) command &rest keys
     &key input output error-output error directory env env-mode shell
       element-type external-format process-group)
  (declare (ignore input output error-output error directory env env-mode shell
                   element-type external-format process-group))
  (push (cons command keys) (backend-calls b))
  (make-instance 'process-protocol:process-handle))

(deftest run-forwards-keys
  (let ((b (make-instance 'recording-backend)))
    (process-protocol:run '("x") :backend b :env '(("A" . "1")) :env-mode :replace
                                 :output :string :error-output nil :timeout 2)
    (let ((call (first (backend-calls b))))
      (ok (equal '("x") (car call)))
      (ok (eq :replace (getf (cdr call) :env-mode)))
      (ok (eq :string (getf (cdr call) :output)))
      (ok (= 2 (getf (cdr call) :timeout)))
      (ng (getf (cdr call) :backend)))))

(deftest run-forwards-output-limit
  (let ((b (make-instance 'recording-backend)))
    (process-protocol:run '("x") :backend b :output-limit 1024)
    (ok (= 1024 (getf (cdr (first (backend-calls b))) :output-limit)))
    (ng (process-protocol:supports-p :output-limit :backend b)
        "a backend that does not say so does not honour :output-limit")))

;;; Unknown keywords (#63): a misspelt option is an error, never a silently
;;; different process.

(deftest run-refuses-unknown-keywords
  (let ((b (make-instance 'recording-backend)))
    (ok (signals (process-protocol:run '("x") :backend b :stdout :string)
                 'process-protocol:process-error))
    (ok (null (backend-calls b)) "the backend is not called")
    (let ((c (handler-case (process-protocol:run '("x") :backend b :stdin "a")
               (process-protocol:process-error (c) c))))
      (ok (equal '("x") (process-protocol:process-error-command c)))
      (ok (search ":STDIN" (princ-to-string c)) "the report names the keyword"))))

(deftest launch-refuses-unknown-keywords
  (let ((b (make-instance 'recording-backend)))
    (dolist (key '(:stdin :stdout :stderr :timeout :output-limit))
      (ok (signals (process-protocol:launch '("x") :backend b key nil)
                   'process-protocol:process-error)
          (format nil "launch refuses ~s" key)))
    (ok (null (backend-calls b)) "the backend is not called")))

(deftest facade-accepts-every-documented-keyword
  (let ((b (make-instance 'recording-backend)))
    (process-protocol:run '("x") :backend b :input nil :output nil :error-output nil
                                 :error nil :directory nil :env nil :env-mode :merge
                                 :timeout nil :discard-stderr nil :shell nil
                                 :external-format nil :process-group nil :output-limit nil)
    (process-protocol:launch '("x") :backend b :input nil :output nil :error-output nil
                                    :error nil :directory nil :env nil :env-mode :merge
                                    :shell nil :element-type nil :external-format nil
                                    :process-group nil)
    (ok (= 2 (length (backend-calls b))))))

(defclass old-shape-backend (process-protocol:process-backend) ())

(deftest old-backend-method-stays-congruent
  ;; A backend written for 0.9 has no OUTPUT-LIMIT keyword. Its method must still
  ;; be addable (ECL refuses non-congruent methods), and RUN still calls it.
  (ok (eval '(defmethod process-protocol:backend-run
              ((backend old-shape-backend) command
               &key input output error-output error directory env env-mode timeout
               discard-stderr shell external-format process-group)
              (declare (ignore backend input output error-output error directory env
                               env-mode timeout discard-stderr shell external-format
                               process-group))
              (values 0 (format nil "ran ~a" (first command)) ""))))
  (ok (equal "ran x" (nth-value 1 (process-protocol:run '("x") :backend (make-instance 'old-shape-backend)
                                                               :output-limit 10)))
      "the extra keyword is accepted and ignored")
  (ng (process-protocol:supports-p :output-limit :backend (make-instance 'old-shape-backend))))

;;; Backend generics: the method lambda lists published backends use today.
;;; Rule (README, "Backend authors"): a release never adds a required argument
;;; or names a new keyword in a backend generic; new keywords are passed through
;;; &ALLOW-OTHER-KEYS and announced with BACKEND-SUPPORTS-P. Each row below
;;; must keep loading as a method, and must accept a keyword added later.

(defclass frozen-backend (process-protocol:process-backend) ())
(defclass frozen-handle (process-protocol:process-handle) ())

(defparameter *backend-generic-shapes*
  ;; (generic specialised-args method-lambda-list-tail call-args)
  '((process-protocol:backend-run ((b frozen-backend) command)
                                  (&key input output error-output error directory env env-mode timeout
                                        discard-stderr shell external-format process-group)
                                  (backend ("x")))
    (process-protocol:backend-launch ((b frozen-backend) command)
                                     (&key input output error-output error directory env env-mode shell
                                           element-type external-format process-group)
                                     (backend ("x")))
    (process-protocol:process-wait ((h frozen-handle)) (&key timeout) (handle))
    (process-protocol:process-kill ((h frozen-handle)) (&key force tree) (handle))
    (process-protocol:process-send-signal ((h frozen-handle) signum) (&key tree) (handle 2))
    (process-protocol:process-alive-p ((h frozen-handle)) () (handle))
    (process-protocol:process-stdin ((h frozen-handle)) () (handle))
    (process-protocol:process-stdout ((h frozen-handle)) () (handle))
    (process-protocol:process-stderr ((h frozen-handle)) () (handle))
    (process-protocol:process-exit-code ((h frozen-handle)) () (handle))
    (process-protocol:process-pid ((h frozen-handle)) () (handle))
    (process-protocol:backend-supports-p ((b frozen-backend) capability) ()
                                         (backend :pid))))

(defparameter *not-backend-generics*
  ;; Condition slot readers: generic, but not implemented by backends.
  '(process-protocol:environment-unsupported-error-name
    process-protocol:environment-unsupported-error-operation
    process-protocol:environment-unsupported-error-reason
    process-protocol:process-error-cause
    process-protocol:process-error-command
    process-protocol:process-error-message
    process-protocol:process-group-error-process
    process-protocol:process-signal-error-signum
    process-protocol:process-timeout-error-process
    process-protocol:process-timeout-error-timeout
    process-protocol:url-opener-error-exit-code
    process-protocol:url-refused-reason
    process-protocol:url-refused-scheme))

(deftest every-exported-generic-has-a-frozen-shape
  (do-external-symbols (s :process-protocol)
    (when (and (fboundp s) (typep (fdefinition s) 'generic-function))
      (ok (or (assoc s *backend-generic-shapes*) (member s *not-backend-generics*))
          (format nil "~s: add its method lambda list to *backend-generic-shapes*" s)))))

(deftest published-backend-method-shapes-load
  (let ((backend (make-instance 'frozen-backend))
        (handle (make-instance 'frozen-handle)))
    (loop for (generic args tail call) in *backend-generic-shapes*
          for vars = (append (mapcar (lambda (a) (if (consp a) (first a) a)) args)
                             (remove-if (lambda (x) (member x lambda-list-keywords))
                                        tail))
          do (ok (handler-case
                     (eval `(defmethod ,generic ,(append args tail)
                              (declare (ignore ,@vars))
                              :frozen))
                   (error (e) (format t "~&~s: ~a~%" generic e) nil))
                 (format nil "~s: a method with the published lambda list loads" generic))
             (let ((call (sublis (list (cons 'backend backend) (cons 'handle handle)) call)))
               (ok (eq :frozen (apply generic call))
                   (format nil "~s: the method runs" generic))
               (when (member '&key tail)
                 (ok (eq :frozen (ignore-errors
                                   (apply generic (append call '(:key-from-a-later-release 1)))))
                     (format nil "~s: a keyword added later reaches the old method" generic)))))))

(deftest launch-forwards-element-type
  (let ((b (make-instance 'recording-backend)))
    (process-protocol:launch '("cat") :backend b :element-type :octets)
    (ok (eq :octets (getf (cdr (first (backend-calls b))) :element-type)))))

;;; Conditions

(deftest timeout-error-slots
  (let* ((h (make-instance 'process-protocol:process-handle))
         (c (make-condition 'process-protocol:process-timeout-error
                            :command '("sleep" "10") :timeout 1 :process h)))
    (ok (typep c 'process-protocol:process-error))
    (ok (equal '("sleep" "10") (process-protocol:process-error-command c)))
    (ok (= 1 (process-protocol:process-timeout-error-timeout c)))
    (ok (eq h (process-protocol:process-timeout-error-process c)))
    (ok (search "sleep" (princ-to-string c)))))

;;; Reports name the program only: arguments may hold tokens (#29).

(deftest timeout-report-hides-arguments
  (let* ((command '("sh" "-c" "sleep 5" "--token=SECRET123"))
         (c (make-condition 'process-protocol:process-timeout-error
                            :command command :timeout 0.3))
         (text (princ-to-string c)))
    (ok (search "sh" text))
    (ng (search "SECRET123" text))
    (ng (search "sleep 5" text))
    (ok (equal command (process-protocol:process-error-command c))
        "the full command stays in the slot")))

(deftest timeout-report-string-command
  (let ((text (princ-to-string (make-condition 'process-protocol:process-timeout-error
                                               :command "curl -H 'Authorization: SECRET123' x"
                                               :timeout 1))))
    (ok (search "curl" text))
    (ng (search "SECRET123" text))))

(deftest group-report-hides-arguments
  (let ((text (princ-to-string (make-condition 'process-protocol:process-group-error
                                               :command '("tool" "--password=SECRET123")))))
    (ok (search "tool" text))
    (ng (search "SECRET123" text))))

(deftest error-cause-slot
  (let* ((cause (make-condition 'simple-error :format-control "boom" :format-arguments '()))
         (c (make-condition 'process-protocol:process-error :cause cause)))
    (ok (eq cause (process-protocol:process-error-cause c)))
    (ok (search "boom" (princ-to-string c)))))
