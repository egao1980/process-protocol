(in-package #:process-protocol/tests)

;;; OPEN-URL (#64). No test starts a program: the backend below records the
;;; command, or *URL-OPENER* is a function. So no browser opens anywhere.

(defclass opener-backend (process-protocol:process-backend)
  ((commands :initform '() :accessor opener-commands)
   (exit :initarg :exit :initform 0 :reader opener-exit
         :documentation "An exit code, :MISSING (does not start) or :RUNNING.")))

(defclass opener-handle (process-protocol:process-handle)
  ((exit :initarg :exit :reader opener-exit)))

(defmethod process-protocol:backend-launch ((b opener-backend) command &key shell &allow-other-keys)
  (push (list command :shell shell) (opener-commands b))
  (when (eq :missing (opener-exit b))
    (error 'process-protocol:process-error :message "cannot run program" :command command))
  (make-instance 'opener-handle :exit (opener-exit b)))

(defmethod process-protocol:process-wait ((h opener-handle) &key timeout &allow-other-keys)
  (if (eq :running (opener-exit h))
      (error 'process-protocol:process-timeout-error :timeout timeout :process h)
      (opener-exit h)))

(defun open-recorded (url &rest keys &key (exit 0) &allow-other-keys)
  "OPEN-URL on a recording backend. → (values result commands)."
  (let ((b (make-instance 'opener-backend :exit exit))
        (process-protocol:*url-opener* '("opener" "--flag")))
    (values (apply #'process-protocol:open-url url :backend b :allow-other-keys t
                                                   (loop for (k v) on keys by #'cddr
                                                         unless (eq k :exit) append (list k v)))
            (opener-commands b))))

(defun refusal (url &rest keys)
  "(reason scheme) of the URL-REFUSED that URL gets; checks that nothing ran."
  (let ((ran nil))
    (handler-case
        (let ((process-protocol:*url-opener* (lambda (u) (setf ran u))))
          (apply #'process-protocol:open-url url keys)
          (list :opened ran))
      (process-protocol:url-refused (c)
        (if ran
            (list :ran-anyway ran)
            (list (process-protocol:url-refused-reason c)
                  (process-protocol:url-refused-scheme c)))))))

(deftest open-url-passes-one-argument-and-no-shell
  (dolist (url '("http://example.org"
                 "https://example.org/a?b=1&c=%22$(x)'*#d"
                 "HTTP://127.0.0.1:8080/"
                 "http://[::1]:8080/x"))
    (multiple-value-bind (result commands) (open-recorded url)
      (ok (eq t result))
      (ok (equal (list (list (list "opener" "--flag" url) :shell nil)) commands) url))))

(deftest open-url-refuses-other-schemes
  (ok (equal '(:scheme "file") (refusal "file:///etc/passwd")))
  (ok (equal '(:scheme "javascript") (refusal "JavaScript:alert(1)")))
  (ok (equal '(:scheme "mailto") (refusal "mailto:a@example.org")))
  (ok (equal '(:scheme "c") (refusal "C:\\Windows\\System32\\calc.exe")))
  (ok (equal '(:scheme "http") (refusal "http://example.org" :schemes '("https"))))
  (ok (equal '(:opened "mailto:a@example.org")
             (refusal "mailto:a@example.org" :schemes '("Mailto")))
      "unless the caller allows the scheme"))

(deftest open-url-refuses-what-is-no-url
  (dolist (text (list "" "example.org" "/usr/bin/true" "-a Calculator" "://x" "1http://x"))
    (ok (equal '(:syntax nil) (refusal text)) (prin1-to-string text)))
  (dolist (text (list "http:" "http:/" "http://" "http:///x" "http:x" "http://?q" "http://:80/"
                      "http://x/a b" "http://x/\"" "http://x\\y" "http://x/^" "http://x/|calc"
                      "http://x/<" "http://x/`id`"
                      (format nil "http://x/~C" (code-char 233))
                      (format nil "http://x/~Cy" (code-char 10))
                      (format nil "http://x/~Cy" (code-char 0))))
    (ok (equal '(:syntax "http") (refusal text)) (prin1-to-string text)))
  (ok (signals (process-protocol:open-url #p"/tmp/x") 'type-error)))

(deftest open-url-reports-hold-no-url
  (dolist (c (list (handler-case (open-recorded "ftp://x/?token=s3cret") (error (c) c))
                   (handler-case (open-recorded "http://x/ ?token=s3cret") (error (c) c))
                   (handler-case (open-recorded "http://x/?token=s3cret" :exit 3) (error (c) c))
                   (handler-case (open-recorded "http://x/?token=s3cret" :exit :missing)
                     (error (c) c))))
    (ok (typep c 'process-protocol:process-error))
    (ok (null (search "s3cret" (princ-to-string c))) (princ-to-string c))))

(deftest open-url-opener-failures
  (let ((c (handler-case (open-recorded "http://x/" :exit 3) (error (c) c))))
    (ok (typep c 'process-protocol:url-opener-error))
    (ok (eql 3 (process-protocol:url-opener-error-exit-code c))))
  (let ((c (handler-case (open-recorded "http://x/" :exit :missing) (error (c) c))))
    (ok (typep c 'process-protocol:url-opener-error))
    (ok (typep (process-protocol:process-error-cause c) 'process-protocol:process-error)))
  (ok (eq t (open-recorded "http://x/" :exit :running))
      "a program that keeps running is the browser itself")
  (let ((opened nil))
    (ok (eq t (handler-bind ((process-protocol:url-opener-error
                               (lambda (c)
                                 (use-value (lambda (u) (setf opened u)) c))))
                (open-recorded "http://x/" :exit :missing))))
    (ok (equal "http://x/" opened) "USE-VALUE takes another opener")))

(deftest find-url-opener-by-platform
  (let* ((process-protocol:*url-opener* nil)
         (opener (process-protocol:find-url-opener)))
    (cond ((process-protocol:windows-p)
           (ok (uiop:file-exists-p (uiop:parse-native-namestring (first opener))))
           (ok (equal "url.dll,FileProtocolHandler" (second opener))))
          ((uiop:os-macosx-p)
           (ok (equal '("/usr/bin/open") opener))
           (ok (uiop:file-exists-p (first opener))))
          (t (ok (or (null opener) (uiop:file-exists-p (first opener)))))))
  (let ((process-protocol:*url-opener* "firefox"))
    (ok (equal '("firefox") (process-protocol:find-url-opener)))))
