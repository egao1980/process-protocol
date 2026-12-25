(in-package #:process-protocol)

;;; Command lines (process-protocol#37): the grammar that turns one command
;;; string into the argv list RUN / LAUNCH take. Pure: no filesystem access.
;;; The CreateProcess program search for an unquoted path with spaces is
;;; cl-stack-pathlib's RESOLVE-COMMAND-LINE, built on COMMAND-LINE-WORDS.

(defstruct (command-line-word
            (:constructor %make-command-line-word (text start end quoted-p))
            (:copier nil)
            (:predicate nil))
  "One word of a command line: its argument text, its raw span in the
input and whether it was quoted. For an unquoted word the text is exactly
(SUBSEQ input START END). Read it with COMMAND-LINE-WORD-TEXT, -START, -END
and -QUOTED-P (plain functions: nothing specialises them)."
  (text "" :type string :read-only t)
  (start 0 :type (integer 0) :read-only t)
  (end 0 :type (integer 0) :read-only t)
  (quoted-p nil :read-only t))

(defmethod print-object ((word command-line-word) stream)
  (print-unreadable-object (word stream :type t)
    (format stream "~s ~d-~d~:[~; quoted~]"
            (command-line-word-text word) (command-line-word-start word)
            (command-line-word-end word) (command-line-word-quoted-p word))))

(define-condition command-line-syntax-error (process-error)
  ((%string :initarg :string :reader %syntax-error-string
            :documentation "The whole input.")
   (%position :initarg :position :reader %syntax-error-position
              :documentation "Index of the opening quote that is never closed."))
  (:documentation "A :POSIX command line has an unterminated ' or \" quote. The
COMMAND slot of PROCESS-ERROR holds the input too; the report names only the
program, since arguments may hold tokens (process-protocol#29).")
  (:report (lambda (c s)
             (let ((string (%syntax-error-string c))
                   (position (%syntax-error-position c)))
               (format s "unterminated ~a at position ~d~@[ in command ~a~]"
                       (if (and (stringp string) (integerp position)
                                (< -1 position (length string)))
                           (char string position)
                           "quote")
                       position
                       (%command-program (process-error-command c)))))))

(defun command-line-syntax-error-string (condition)
  "The whole command line CONDITION (a COMMAND-LINE-SYNTAX-ERROR) was signalled for."
  (%syntax-error-string condition))

(defun command-line-syntax-error-position (condition)
  "Index of the opening quote CONDITION (a COMMAND-LINE-SYNTAX-ERROR) found unterminated."
  (%syntax-error-position condition))

(defun %make-word (out start end quoted)
  (%make-command-line-word (get-output-stream-string out) start end (and quoted t)))

(defun %posix-blank-p (char)
  (member char '(#\Space #\Tab #\Newline #\Return)))

(defun %windows-blank-p (char)
  (member char '(#\Space #\Tab)))

(defun %scan-words (string blank-p read-word &key skip)
  "Words of STRING as COMMAND-LINE-WORDs. Between words, characters that
BLANK-P accepts are skipped, and so is whatever SKIP (string index → next index
or NIL) passes over. READ-WORD (string start out) writes one word's text to
OUT and returns (values end quoted)."
  (let ((n (length string))
        (i 0)
        (words '())
        (out (make-string-output-stream)))
    (loop
      (loop while (< i n)
            do (let ((next (and skip (funcall skip string i))))
                 (cond ((funcall blank-p (char string i)) (incf i))
                       (next (setf i next))
                       (t (return)))))
      (when (>= i n)
        (return (nreverse words)))
      (let ((start i))
        (multiple-value-bind (end quoted) (funcall read-word string start out)
          (push (%make-word out start end quoted) words)
          (setf i end))))))

(defun %posix-continuation (string i)
  "sh line continuation (backslash newline) at I: the index after it, or NIL."
  (and (< (1+ i) (length string))
       (char= (char string i) #\\)
       (char= (char string (1+ i)) #\Newline)
       (+ i 2)))

(defun %posix-word (string start out)
  "One word under sh word rules, without expansion. → (values end quoted)."
  (let ((n (length string))
        (quoted nil))
    (labels ((unterminated (open)
               (error 'command-line-syntax-error :string string :position open
                                                 :command string))
             (single-quote (i)
               ;; '…': every character as is, up to the next '.
               (let ((close (position #\' string :start (1+ i))))
                 (unless close
                   (unterminated i))
                 (write-string string out :start (1+ i) :end close)
                 (1+ close)))
             (double-quote (i)
               ;; "…": backslash escapes only " \ $ ` and newline.
               (let ((open i))
                 (incf i)
                 (loop
                   (when (>= i n)
                     (unterminated open))
                   (let ((d (char string i)))
                     (cond ((char= d #\")
                            (return (1+ i)))
                           ((and (char= d #\\)
                                 (< (1+ i) n)
                                 (member (char string (1+ i)) '(#\" #\\ #\$ #\` #\Newline)))
                            (unless (char= (char string (1+ i)) #\Newline)
                              (write-char (char string (1+ i)) out))
                            (incf i 2))
                           (t
                            (write-char d out)
                            (incf i)))))))
             (backslash (i)
               ;; \c: c as is; backslash newline: nothing; a final backslash: itself.
               (cond ((= (1+ i) n)
                      (write-char #\\ out)
                      (1+ i))
                     ((char= (char string (1+ i)) #\Newline)
                      (+ i 2))
                     (t
                      (write-char (char string (1+ i)) out)
                      (+ i 2)))))
      (let ((i start))
        (loop while (and (< i n) (not (%posix-blank-p (char string i))))
              do (let ((c (char string i)))
                   (setf i (case c
                             (#\' (setf quoted t) (single-quote i))
                             (#\" (setf quoted t) (double-quote i))
                             (#\\ (setf quoted t) (backslash i))
                             (t (write-char c out) (1+ i))))))
        (values i quoted)))))

(defun %posix-words (string)
  "Words of STRING under sh word rules, without expansion."
  (%scan-words string #'%posix-blank-p #'%posix-word :skip #'%posix-continuation))

(defun %windows-word (string start out)
  "One word under the MSVC CRT / CommandLineToArgvW rules. → (values end quoted)."
  (let ((n (length string))
        (quoted nil)
        (in-quotes nil))
    (labels ((backslash-run (i)
               ;; 2n+1 backslashes and a quote: n backslashes and a literal quote;
               ;; 2n and a quote: n backslashes, the quote is read next;
               ;; not before a quote: all of them as is.
               (let* ((j (or (position-if-not (lambda (ch) (char= ch #\\)) string :start i)
                             n))
                      (k (- j i)))
                 (cond ((and (< j n) (char= (char string j) #\"))
                        (dotimes (x (floor k 2))
                          (write-char #\\ out))
                        (cond ((oddp k)
                               (write-char #\" out)
                               (setf quoted t)
                               (1+ j))
                              (t j)))
                       (t
                        (dotimes (x k)
                          (write-char #\\ out))
                        j))))
             (quote-mark (i)
               ;; " toggles quoting; "" inside quotes is one literal ".
               (setf quoted t)
               (cond ((and in-quotes (< (1+ i) n) (char= (char string (1+ i)) #\"))
                      (write-char #\" out)
                      (+ i 2))
                     (t
                      (setf in-quotes (not in-quotes))
                      (1+ i)))))
      (let ((i start))
        (loop while (and (< i n)
                         (or in-quotes (not (%windows-blank-p (char string i)))))
              do (let ((c (char string i)))
                   (setf i (cond ((char= c #\\) (backslash-run i))
                                 ((char= c #\") (quote-mark i))
                                 (t (write-char c out) (1+ i))))))
        (values i quoted)))))

(defun %windows-words (string)
  "Words of STRING under the MSVC CRT / CommandLineToArgvW rules."
  (%scan-words string #'%windows-blank-p #'%windows-word))

(defun command-line-words (string &key (syntax (if (windows-p) :windows :posix)))
  "The words of the command line STRING, in order, as COMMAND-LINE-WORD instances
(text, span in STRING, quoted flag). SYNTAX is :POSIX (sh word rules, no
expansion) or :WINDOWS (MSVC CRT / CommandLineToArgvW rules); the default
follows WINDOWS-P. Pure: no filesystem access. A non-string STRING or another
SYNTAX is a TYPE-ERROR; an unterminated :POSIX quote signals
COMMAND-LINE-SYNTAX-ERROR."
  (check-type string string)
  (check-type syntax (member :posix :windows))
  (ecase syntax
    (:posix (%posix-words string))
    (:windows (%windows-words string))))

(defun parse-command-line (string &key (syntax (if (windows-p) :windows :posix)))
  "The argv list (a fresh list of fresh strings) of the command line STRING;
NIL for a blank one. Same as the texts of COMMAND-LINE-WORDS, with the same
SYNTAX and conditions."
  (mapcar #'command-line-word-text (command-line-words string :syntax syntax)))

(defun %command-program (command)
  "The program name of COMMAND (a list's first element; for a string, its first
word as PARSE-COMMAND-LINE reads it) for condition reports. Arguments are left
out: they may hold tokens (egao1980/process-protocol#29). The full command
stays in the COMMAND slot."
  (let ((program (if (consp command) (first command) command)))
    (cond ((null program) nil)
          ((and (stringp command)
                (first (handler-case (parse-command-line command)
                         (command-line-syntax-error () nil)))))
          (t
           ;; A list's first element, or a string that does not parse: the
           ;; raw text up to the first blank.
           (let* ((text (princ-to-string program))
                  (start (or (position-if-not #'%posix-blank-p text) (length text))))
             (if (consp command)
                 text
                 (subseq text start (or (position-if #'%posix-blank-p text :start start)
                                        (length text)))))))))
