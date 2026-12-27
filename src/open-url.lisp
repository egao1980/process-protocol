(in-package #:process-protocol)

;;; A URL in the user's default browser (#64). The URL goes to the platform's
;;; program as one argument and never through a shell. Only characters RFC 3986
;;; allows get that far: no space, quote, backslash or control character, so no
;;; command line has to escape anything.

(defvar *url-opener* nil
  "NIL: the system's own program (see FIND-URL-OPENER). Else what OPEN-URL uses in
its place: a program (a string), a list of a program and its leading arguments, or
a function that gets the URL (a test, an application that shows the page itself).")

(defun %file-on-path (name)
  "The native name of the file NAME in an absolute directory of PATH, or NIL."
  (loop for directory in (uiop:split-string (or (environment-variable "PATH") "")
                                            :separator ":")
        for file = (and (plusp (length directory))
                        (char= #\/ (char directory 0))
                        (concatenate 'string (string-right-trim "/" directory) "/" name))
        when (and file (uiop:file-exists-p (uiop:parse-native-namestring file)))
          return file))

(defun find-url-opener ()
  "What OPEN-URL gives the URL to: a function, or a fresh list of strings (a program
and its leading arguments), or NIL when this system has no such program.
*URL-OPENER* when set; else rundll32 on Windows, open on macOS, and the xdg-open on
PATH elsewhere."
  (cond ((functionp *url-opener*) *url-opener*)
        (*url-opener* (copy-list (uiop:ensure-list *url-opener*)))
        ((windows-p)
         (list (format nil "~A\\System32\\rundll32.exe"
                       (or (environment-variable "SystemRoot") "C:\\Windows"))
               "url.dll,FileProtocolHandler"))
        ((uiop:os-macosx-p) (list "/usr/bin/open"))
        (t (let ((file (%file-on-path "xdg-open")))
             (and file (list file))))))

(defun %ascii-alphanumeric-p (char)
  (and (< (char-code char) 128) (alphanumericp char)))

(defun %url-scheme (url)
  "The scheme of URL in lower case, or NIL."
  (let ((end (position #\: url)))
    (and end (plusp end)
         (alpha-char-p (char url 0))
         (every (lambda (c) (or (%ascii-alphanumeric-p c) (find c "+-.")))
                (subseq url 0 end))
         (string-downcase (subseq url 0 end)))))

(defun %url-syntax-problem (url scheme)
  "NIL, or a string that says why URL cannot be opened."
  (cond ((null scheme) "it has no scheme")
        ((notevery (lambda (c) (or (%ascii-alphanumeric-p c)
                                   (find c "-._~:/?#[]@!$&'()*+,;=%")))
                   url)
         "it holds a character that a URL must percent-encode")
        ((and (member scheme '("http" "https") :test #'string=)
              (let ((host (+ 3 (length scheme))))
                (or (<= (length url) host)
                    (string/= "://" url :start2 (length scheme) :end2 host)
                    (find (char url host) "/?#:@"))))
         "it has no host")))

(defun %check-url (url schemes)
  "Signal URL-REFUSED unless OPEN-URL may open URL."
  (let* ((scheme (%url-scheme url))
         (problem (%url-syntax-problem url scheme)))
    (cond ((and scheme (not (member scheme schemes :test #'string-equal)))
           (error 'url-refused
                  :scheme scheme :reason :scheme
                  :message (format nil "URL refused: the scheme ~A is not one of ~{~A~^, ~}"
                                   scheme schemes)))
          (problem
           (error 'url-refused :scheme scheme :reason :syntax
                               :message (format nil "URL refused: ~A" problem))))))

(defun %run-url-opener (opener url backend timeout)
  "Start OPENER (a list) on URL. A program that is still running after TIMEOUT seconds
is taken to be the browser itself."
  (let* ((null-device (uiop:null-device-pathname))
         (process
           (handler-case (launch (append opener (list url))
                                 :input null-device :output null-device
                                 :error-output null-device :backend backend)
             (process-error (cause)
               (error 'url-opener-error
                      :command opener :cause cause
                      :message (format nil "the program that opens URLs did not start: ~A"
                                       (first opener))))))
         (code (handler-case (wait process :timeout timeout)
                 (process-timeout-error () 0))))
    (unless (eql code 0)
      (error 'url-opener-error
             :command opener :exit-code code
             :message (format nil "the program that opens URLs failed with exit code ~A: ~A"
                              code (first opener))))))

(defun open-url (url &key (schemes '("http" "https")) (backend *process-backend*) (timeout 5))
  "Open the string URL in the user's default browser. → T once the system's program
took it; whether a window opened is not known.

SCHEMES: the schemes allowed (strings, any case). Any other one, and a URL without a
scheme or with a character RFC 3986 does not allow, is refused with URL-REFUSED before
anything runs. Allow file, javascript or an application's own scheme only for a URL
you made yourself.

The URL is one argument of FIND-URL-OPENER's program, never part of a shell command;
others on this machine can read it in the process list. No program, one that does not
start or one that fails within TIMEOUT seconds is a URL-OPENER-ERROR with the restart
USE-VALUE, which takes another opener (as *URL-OPENER*)."
  (check-type url string)
  (%check-url url schemes)
  (labels ((attempt ()
             (restart-case
                 (let ((opener (find-url-opener)))
                   (cond ((functionp opener) (funcall opener url))
                         (opener (%run-url-opener opener url (%ensure-backend backend) timeout))
                         (t (error 'url-opener-error
                                   :message "no program that opens URLs was found (xdg-open is not on PATH)"))))
               (use-value (opener)
                 :report "Use another opener: a program, a list with its arguments, or a function."
                 :interactive (lambda ()
                                (format *query-io* "~&Program: ")
                                (finish-output *query-io*)
                                (list (read-line *query-io*)))
                 (let ((*url-opener* opener))
                   (attempt))))))
    (attempt)
    t))
