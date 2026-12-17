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
