(in-package #:process-protocol/tests)

;;; 0.4.0: process groups, tree kill, pid, capability query (#9).
;;; RECORDING-BACKEND is defined in protocol-test.lisp.

(defclass recording-handle (process-protocol:process-handle)
  ((kills :initform '() :accessor handle-kills)))

(defmethod process-protocol:process-kill ((h recording-handle) &rest keys &key force tree)
  (declare (ignore force tree))
  (push keys (handle-kills h))
  t)

(defmethod process-protocol:process-pid ((h recording-handle))
  4242)

(defmethod process-protocol:backend-supports-p ((b recording-backend) (capability (eql :pid)))
  t)

(deftest kill-forwards-tree
  (let ((h (make-instance 'recording-handle)))
    (process-protocol:kill h :tree t :force t)
    (process-protocol:kill h)
    (let ((calls (reverse (handle-kills h))))
      (ok (eq t (getf (first calls) :tree)))
      (ok (eq t (getf (first calls) :force)))
      (ng (getf (second calls) :tree))
      (ng (getf (second calls) :force)))))

(deftest launch-and-run-forward-process-group
  (let ((b (make-instance 'recording-backend)))
    (process-protocol:launch '("sh") :backend b :process-group t)
    (ok (eq t (getf (cdr (first (backend-calls b))) :process-group)))
    (process-protocol:run '("sh") :backend b :process-group t :timeout 1)
    (ok (eq t (getf (cdr (first (backend-calls b))) :process-group)))))

(deftest pid-default-and-facade
  (ok (null (process-protocol:pid (make-instance 'process-protocol:process-handle))))
  (ok (eql 4242 (process-protocol:pid (make-instance 'recording-handle)))))

(deftest supports-p-default-nil
  (let ((b (make-instance 'recording-backend)))
    (ng (process-protocol:supports-p :process-group :backend b))
    (ng (process-protocol:supports-p :inherit-stdio :backend b)
        "#15: a backend that does not say so cannot inherit stdio")
    (ng (process-protocol:supports-p :no-such-capability :backend b))
    (ok (process-protocol:supports-p :pid :backend b))
    (let ((process-protocol:*process-backend* b))
      (ok (process-protocol:supports-p :pid)))))

(deftest supports-p-no-backend
  (let ((process-protocol:*process-backend* nil))
    (ok (signals (process-protocol:supports-p :pid) 'process-protocol:process-error))))

(deftest group-error-condition
  (let* ((h (make-instance 'process-protocol:process-handle))
         (c (make-condition 'process-protocol:process-group-error
                            :command '("sh") :process h)))
    (ok (typep c 'process-protocol:process-error))
    (ok (eq h (process-protocol:process-group-error-process c)))
    (ok (search "process group" (princ-to-string c)))))

(defclass signalling-handle (recording-handle) ())

(defmethod process-protocol:process-send-signal ((h signalling-handle) signum &key tree)
  (push (list signum tree) (handle-kills h))
  t)

(deftest kill-sends-only-the-chosen-signal
  (let ((h (make-instance 'signalling-handle))
        (int (process-protocol:signal-number :int)))
    (ok (eq t (process-protocol:kill h :signal :int :force t)))
    (ok (eq t (process-protocol:kill h :signal int :tree t)))
    (ok (equal (list (list int t) (list int nil)) (handle-kills h)))))

(deftest legacy-kill-never-substitutes-termination
  (let ((h (make-instance 'recording-handle)))
    (ok (signals (process-protocol:kill h :signal :int)
                 'process-protocol:process-not-supported))
    (ok (null (handle-kills h)))))

(deftest kill-reuses-signal-number-restart
  (let ((h (make-instance 'signalling-handle)))
    (handler-bind ((process-protocol:process-signal-error
                     (lambda (c) (use-value :int c))))
      (process-protocol:kill h :signal :no-such-signal))
    (ok (equal (list (list (process-protocol:signal-number :int) nil))
               (handle-kills h)))))

(deftest kill-signal-nil-terminates
  (let ((h (make-instance 'signalling-handle)))
    (ok (eq t (process-protocol:kill h :signal nil :force t :tree t)))
    (let ((call (first (handle-kills h))))
      (ok (eq t (getf call :force)))
      (ok (eq t (getf call :tree)))
      (ok (eq 1 (length (handle-kills h)))
          "signal nil uses process-kill, not process-send-signal"))))

(defclass waiting-handle (process-protocol:process-handle)
  ((waits :initform '() :accessor handle-waits)))

(defmethod process-protocol:process-wait ((h waiting-handle) &rest keys &key &allow-other-keys)
  (push keys (handle-waits h))
  0)

(deftest wait-forwards-later-keywords
  ;; #57: the facade passes keywords added after 0.10.1 through, as RUN does.
  (let ((h (make-instance 'waiting-handle)))
    (ok (eql 0 (process-protocol:wait h :timeout 5 :poll-interval 1/10)))
    (ok (equal '(:timeout 5 :poll-interval 1/10) (first (handle-waits h))))
    (process-protocol:wait h)
    (ok (equal '() (first (handle-waits h))) "nothing added when nothing given")))

(defclass key-recording-backend (process-protocol:process-backend)
  ((calls :initform '() :accessor backend-calls)))

(defmethod process-protocol:backend-run ((b key-recording-backend) command &rest keys &key &allow-other-keys)
  (declare (ignore command))
  (push keys (backend-calls b))
  (values 0 #() #() nil))

(deftest run-drops-every-backend-key
  (let ((b (make-instance 'key-recording-backend)))
    (process-protocol:run '("x") :backend b :timeout 1 :backend :ignored)
    (ok (equal '(:timeout 1) (first (backend-calls b)))
        "a repeated :BACKEND does not reach the backend")))
