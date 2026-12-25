(in-package #:process-protocol)

;;; Shared option semantics for BACKEND-RUN / BACKEND-LAUNCH.
;;; Pure functions: backends call them so every backend means the same thing.

(deftype octet-vector ()
  "What BACKEND-RUN returns for :OCTETS capture."
  '(simple-array (unsigned-byte 8) (*)))

(defun windows-p ()
  "True on Windows (feature :WIN32, :WINDOWS or :MSWINDOWS)."
  (and (or (member :win32 *features*)
           (member :windows *features*)
           (member :mswindows *features*))
       t))

;;; Environment

(defun %bad-env (entry)
  (error 'process-error
         :message (format nil "bad :env entry ~s — want (name . value) or \"NAME=VALUE\"" entry)))

(defun %env-entry (entry &key lenient)
  "ENTRY as (name . value). Strings are \"NAME=VALUE\". LENIENT keeps junk
inherited entries (no =) as name-only variables instead of signalling."
  (cond
    ((and (consp entry) (stringp (car entry))
          (or (null (cdr entry)) (stringp (cdr entry))))
     (cons (car entry) (cdr entry)))
    ((stringp entry)
     ;; Windows keeps per-drive entries like "=C:=C:\\" — the name may start with =.
     (let ((pos (position #\= entry :start (min 1 (length entry)))))
       (cond (pos (cons (subseq entry 0 pos) (subseq entry (1+ pos))))
             (lenient (cons entry ""))
             (t (%bad-env entry)))))
    (t (%bad-env entry))))

(defun merge-environment (env &key base (mode :merge) (case-insensitive (windows-p)))
  "The child environment for :ENV / :ENV-MODE, as an alist ((name . value) …).

ENV is a list whose entries are (name . value) conses or \"NAME=VALUE\"
strings (the 0.2 shape). A NIL value unsets the variable. Later entries win.
MODE :MERGE (default) starts from BASE (the inherited environment, same entry
shapes) and adds / overrides / unsets ENV. MODE :REPLACE ignores BASE: the
child sees ENV only. Names compare case-insensitively when CASE-INSENSITIVE
\(default: on Windows)."
  (check-type mode (member :merge :replace))
  (let ((table (make-hash-table :test (if case-insensitive #'equalp #'equal)))
        (order 0))
    ;; name -> (order . entry); a later put moves the entry to the end.
    (flet ((put (entry)
             (if (cdr entry)
                 (setf (gethash (car entry) table) (cons (incf order) entry))
                 (remhash (car entry) table))))
      (when (eq mode :merge)
        (dolist (e base)
          (put (%env-entry e :lenient t))))
      (dolist (e env)
        (put (%env-entry e))))
    (mapcar #'cdr (sort (loop for v being the hash-values of table collect v) #'< :key #'car))))

(defun environment-strings (alist)
  "ALIST ((name . value) …) as a list of \"NAME=VALUE\" strings."
  (loop for (name . value) in alist
        collect (concatenate 'string name "=" value)))

;;; Capture / stream element types

(defparameter *data-kinds* '((:octets (unsigned-byte 8)) (:string character))
  "Each row: the capture keyword and the stream element type it stands for.
Either one designates the row.")

(defun %data-kind (spec)
  (find-if (lambda (row) (or (eq spec (first row)) (equal spec (second row)))) *data-kinds*))

(defun normalize-capture (spec &optional (key :output))
  "BACKEND-RUN :OUTPUT / :ERROR-OUTPUT designator → :OCTETS, :STRING or NIL.
:OCTETS or (UNSIGNED-BYTE 8) → exact bytes (OCTET-VECTOR); :STRING or
CHARACTER → string decoded with :EXTERNAL-FORMAT; NIL → discarded (an empty
OCTET-VECTOR is returned)."
  (cond
    ((null spec) nil)
    ((first (%data-kind spec)))
    (t (error 'process-error
              :message (format nil "bad ~s ~s — want :octets, :string or NIL" key spec)))))

(defun normalize-element-type (spec)
  "BACKEND-LAUNCH :ELEMENT-TYPE designator → CHARACTER or (UNSIGNED-BYTE 8).
NIL, :STRING or CHARACTER → CHARACTER; :OCTETS or (UNSIGNED-BYTE 8) → octets."
  (cond
    ((null spec) 'character)
    ((second (%data-kind spec)))
    (t (error 'process-error
              :message (format nil "bad :element-type ~s — want :octets or CHARACTER" spec)))))

;;; Text encoding

(defun default-external-format (&optional (locale (locale-protocol:current-locale)))
  "The encoding a backend uses for text pipes when the caller leaves
:EXTERNAL-FORMAT out: LOCALE's :ENCODING parameter, an IANA keyword (:UTF-8,
:EUC-JP, :SHIFT_JIS, :WINDOWS-1251), unchanged. LOCALE defaults to the current
locale. Read at each call, never cached. Turning the keyword into the Lisp's
own external-format designator is the backend's job (encoding-protocol). The
child's LANG / LC_ALL are neither read nor changed."
  (values (locale-protocol:locale-parameter :encoding locale)))
