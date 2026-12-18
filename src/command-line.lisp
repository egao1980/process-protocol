(in-package #:process-protocol)

;;; Command lines (process-protocol#37): the grammar that turns one command
;;; string into the argv list RUN / LAUNCH take. Pure: no filesystem access.
;;; The CreateProcess program search for an unquoted path with spaces is
;;; cl-stack-pathlib's RESOLVE-COMMAND-LINE, built on COMMAND-LINE-WORDS.

(defclass command-line-word ()
  ((text :initarg :text :reader %word-text
         :documentation "The argument, as PARSE-COMMAND-LINE returns it.")
   (start :initarg :start :reader %word-start
          :documentation "Index in the input of the word's first character (an opening quote included).")
   (end :initarg :end :reader %word-end
        :documentation "Index after the word's last character (a closing quote included; an open quote: the input's length).")
   (quoted-p :initarg :quoted-p :reader %word-quoted-p
             :documentation "True when the word's raw text holds a quoting or escaping character of its syntax."))
  (:documentation "One word of a command line: its argument text, its raw span in the
input and whether it was quoted. For an unquoted word the text is exactly
(SUBSEQ input START END). Read it with COMMAND-LINE-WORD-TEXT, -START, -END
and -QUOTED-P."))

;;; The exported readers are plain functions, not slot generics: the exported
;;; generics of this package are the backend protocol (tests freeze their
;;; shapes), and nothing should specialise these.

(defun command-line-word-text (word)
  "The argument WORD stands for, as PARSE-COMMAND-LINE returns it."
  (%word-text word))

(defun command-line-word-start (word)
  "Index in the input of WORD's first character (an opening quote included)."
  (%word-start word))

(defun command-line-word-end (word)
  "Index after WORD's last character (a closing quote included; for a quote
left open, the input's length)."
  (%word-end word))

(defun command-line-word-quoted-p (word)
  "True when WORD's raw text holds a quoting or escaping character of its
syntax (:POSIX ' \" \\, :WINDOWS \" only)."
  (%word-quoted-p word))

(defmethod print-object ((word command-line-word) stream)
  (print-unreadable-object (word stream :type t)
    (format stream "~s ~d-~d~:[~; quoted~]"
            (%word-text word) (%word-start word)
            (%word-end word) (%word-quoted-p word))))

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
  (make-instance 'command-line-word :text (get-output-stream-string out)
                                    :start start :end end :quoted-p quoted))

(defun %posix-blank-p (char)
  (member char '(#\Space #\Tab #\Newline #\Return)))

(defun %windows-blank-p (char)
  (member char '(#\Space #\Tab)))

(defun %posix-words (string)
  "Words of STRING under sh word rules, without expansion."
  (let ((n (length string))
        (i 0)
        (words '())
        (out (make-string-output-stream)))
    (flet ((unterminated (open)
             (error 'command-line-syntax-error :string string :position open
                                               :command string))
           (continuation-p (k)
             (and (< (1+ k) n)
                  (char= (char string k) #\\)
                  (char= (char string (1+ k)) #\Newline))))
      (loop
        ;; Blanks and line continuations between words start no word.
        (loop while (< i n)
              do (cond ((%posix-blank-p (char string i)) (incf i))
                       ((continuation-p i) (incf i 2))
                       (t (return))))
        (when (>= i n)
          (return (nreverse words)))
        (let ((start i)
              (quoted nil))
          (loop while (and (< i n) (not (%posix-blank-p (char string i))))
                do (let ((c (char string i)))
                     (case c
                       (#\'
                        (setf quoted t)
                        (let ((close (position #\' string :start (1+ i))))
                          (unless close
                            (unterminated i))
                          (write-string string out :start (1+ i) :end close)
                          (setf i (1+ close))))
                       (#\"
                        (setf quoted t)
                        (let ((open i))
                          (incf i)
                          (loop
                            (when (>= i n)
                              (unterminated open))
                            (let ((d (char string i)))
                              (cond ((char= d #\")
                                     (incf i)
                                     (return))
                                    ((and (char= d #\\)
                                          (< (1+ i) n)
                                          (member (char string (1+ i))
                                                  '(#\" #\\ #\$ #\` #\Newline)))
                                     (unless (char= (char string (1+ i)) #\Newline)
                                       (write-char (char string (1+ i)) out))
                                     (incf i 2))
                                    (t
                                     (write-char d out)
                                     (incf i)))))))
                       (#\\
                        (setf quoted t)
                        (cond ((= (1+ i) n)
                               (write-char #\\ out)
                               (incf i))
                              ((char= (char string (1+ i)) #\Newline)
                               (incf i 2))
                              (t
                               (write-char (char string (1+ i)) out)
                               (incf i 2))))
                       (t
                        (write-char c out)
                        (incf i)))))
          (push (%make-word out start i quoted) words))))))

(defun %windows-words (string)
  "Words of STRING under the MSVC CRT / CommandLineToArgvW rules."
  (let ((n (length string))
        (i 0)
        (words '())
        (out (make-string-output-stream)))
    (loop
      (loop while (and (< i n) (%windows-blank-p (char string i)))
            do (incf i))
      (when (>= i n)
        (return (nreverse words)))
      (let ((start i)
            (quoted nil)
            (in-quotes nil))
        (loop while (and (< i n)
                         (or in-quotes (not (%windows-blank-p (char string i)))))
              do (let ((c (char string i)))
                   (cond ((char= c #\\)
                          (let* ((j (or (position-if-not (lambda (ch) (char= ch #\\))
                                                         string :start i)
                                        n))
                                 (k (- j i)))
                            (cond ((and (< j n) (char= (char string j) #\"))
                                   ;; 2n+1: n backslashes and a literal quote;
                                   ;; 2n: n backslashes, the quote is handled next.
                                   (dotimes (x (floor k 2))
                                     (write-char #\\ out))
                                   (cond ((oddp k)
                                          (write-char #\" out)
                                          (setf quoted t
                                                i (1+ j)))
                                         (t
                                          (setf i j))))
                                  (t
                                   (dotimes (x k)
                                     (write-char #\\ out))
                                   (setf i j)))))
                         ((char= c #\")
                          (setf quoted t)
                          (cond ((and in-quotes
                                      (< (1+ i) n)
                                      (char= (char string (1+ i)) #\"))
                                 (write-char #\" out)
                                 (incf i 2))
                                (t
                                 (setf in-quotes (not in-quotes))
                                 (incf i))))
                         (t
                          (write-char c out)
                          (incf i)))))
        (push (%make-word out start i quoted) words)))))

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
