(in-package #:process-protocol/tests)

;;; parse-command-line: a command string to an argv list (process-protocol#37).
;;; Contract for the brief section "Command lines (0.12.0)" in
;;; cl-stack docs/capabilities/process.md.

(defun pcl (string &rest keys)
  (apply #'process-protocol:parse-command-line string keys))

(defun posix (string &rest keys)
  (apply #'pcl string :syntax :posix keys))

(defun win (string &rest keys)
  (apply #'pcl string :syntax :windows keys))

(defun syntax-error-of (thunk)
  "The COMMAND-LINE-SYNTAX-ERROR THUNK signals, or NIL."
  (handler-case (progn (funcall thunk) nil)
    (process-protocol:command-line-syntax-error (e) e)))

;;; Words and blanks

(deftest posix-words
  (ok (equal '("a" "b" "c") (posix "a b  c")))
  (ok (equal '("a" "b" "c") (posix (format nil "  a~Cb~%c~C" #\Tab #\Return))))
  (ok (null (posix "")))
  (ok (null (posix (format nil " ~C ~%" #\Tab)))))

(deftest result-is-fresh-strings
  (let ((argv (posix "ab cd")))
    (ok (every #'stringp argv))
    (setf (char (first argv) 0) #\z)
    (ok (equal '("ab" "cd") (posix "ab cd")))))

;;; :posix quotes and escapes (no expansion: not a shell)

(deftest posix-quotes
  (ok (equal '("a b" "c d") (posix "'a b' \"c d\"")))
  (ok (equal '("ab cd") (posix "a'b c'd")) "quoted parts join the word around them")
  (ok (equal '("") (posix "''")) "an empty quoted word is an argument")
  (ok (equal '("x" "") (posix "x \"\"")))
  (ok (equal '("a\"b") (posix "'a\"b'")))
  (ok (equal '("it's") (posix "\"it's\""))))

(deftest posix-backslashes
  (ok (equal '("a b") (posix "a\\ b")) "outside quotes a backslash escapes any character")
  (ok (equal '("'" "\"") (posix "\\' \\\"")))
  (ok (equal '("a\\b") (posix "'a\\b'")) "single quotes keep backslashes")
  (ok (equal '("a\"b" "c\\d") (posix "\"a\\\"b\" \"c\\\\d\""))
      "in double quotes \\\" and \\\\ are escapes")
  (ok (equal '("a\\nb") (posix "\"a\\nb\""))
      "in double quotes another backslash stays")
  (ok (equal '("ab") (posix (format nil "a\\~%b")))
      "backslash-newline outside quotes is removed")
  (ok (equal '("a\\") (posix "a\\")) "a trailing backslash stays"))

(deftest posix-no-expansion
  (ok (equal '("echo" "$HOME" "*" "~" "|" "x;y" ">out")
             (posix "echo $HOME * ~ | x;y >out"))))

(deftest posix-unterminated-quote
  (let ((e (syntax-error-of (lambda () (posix "a 'b c")))))
    (ok (typep e 'process-protocol:command-line-syntax-error))
    (ok (typep e 'process-protocol:process-error))
    (ok (equal "a 'b c" (and e (process-protocol:command-line-syntax-error-string e))))
    (ok (eql 2 (and e (process-protocol:command-line-syntax-error-position e)))
        "position is the opening quote")
    (ok (stringp (and e (princ-to-string e)))))
  (let ((e (syntax-error-of (lambda () (posix "ab \"c")))))
    (ok (eql 3 (and e (process-protocol:command-line-syntax-error-position e))))))

;;; :windows (MSVC CRT / CommandLineToArgvW rules)

(deftest windows-words
  (ok (equal '("abc" "d" "e") (win "\"abc\" d e")))
  (ok (equal '("a" "b") (win (format nil " a~Cb " #\Tab))))
  (ok (equal (list (format nil "a~%b")) (win (format nil "a~%b")))
      "only space and tab separate")
  (ok (null (win "  ")))
  (ok (equal '("x" "") (win "x \"\""))))

(deftest windows-backslashes
  (ok (equal '("C:\\Program" "Files\\x") (win "C:\\Program Files\\x"))
      "backslashes not before a quote are literal")
  (ok (equal '("C:\\Program Files\\x" "y") (win "\"C:\\Program Files\\x\" y")))
  (ok (equal '("a\\\\b" "c") (win "a\\\\b c")))
  (ok (equal '("a\"b") (win "a\\\"b")) "2n+1 backslashes and a quote: n and a literal quote")
  (ok (equal '("a\\b c") (win "a\\\\\"b c\"")) "2n backslashes and a quote: n, and the quote toggles")
  (ok (equal '("a\\\"b") (win "a\\\\\\\"b")))
  (ok (equal '("dir\\" "x") (win "\"dir\\\\\" x")) "a quoted path ending in a backslash"))

(deftest windows-quotes
  (ok (equal '("a\"b") (win "\"a\"\"b\"")) "\"\" inside quotes is a literal quote")
  (ok (equal '("de fg" "h") (win "d\"e f\"g h")))
  (ok (equal '("a" "b c") (win "a \"b c")) "the end closes an open quote, no error")
  (ok (equal '("it's") (win "it's")) "a single quote is an ordinary character"))

(deftest default-syntax-follows-platform
  (let ((text "a\\\"b 'c d'"))
    (ok (equal (pcl text)
               (pcl text :syntax (if (process-protocol:windows-p) :windows :posix))))))

(deftest bad-arguments
  (ok (signals (pcl 42) 'type-error))
  (ok (signals (pcl "a" :syntax :cmd) 'type-error)))

;;; command-line-words: each word's text, its span in the input and whether it
;;; was quoted (what cl-stack-pathlib's program search needs).

(defun words (string syntax)
  (process-protocol:command-line-words string :syntax syntax))

(defun word-fields (string syntax)
  (mapcar (lambda (w)
            (list (process-protocol:command-line-word-text w)
                  (process-protocol:command-line-word-start w)
                  (process-protocol:command-line-word-end w)
                  (and (process-protocol:command-line-word-quoted-p w) t)))
          (words string syntax)))

(deftest words-posix-spans
  (ok (every (lambda (w) (typep w 'process-protocol:command-line-word))
             (words "a b" :posix)))
  (ok (equal '(("ab" 0 2 nil) ("c de" 4 10 t) ("f" 11 12 nil))
             (word-fields "ab  'c d'e f" :posix))
      "start at the word's first character, end after its last (quotes included)")
  (ok (equal '(("a b" 0 4 t)) (word-fields "a\\ b" :posix)) "a backslash makes a word quoted")
  (ok (null (words "  " :posix))))

(deftest words-windows-spans
  (ok (equal '(("C:\\Program" 0 10 nil) ("Files\\x" 11 18 nil) ("a b" 19 24 t))
             (word-fields "C:\\Program Files\\x \"a b\"" :windows))
      "backslashes not before a quote leave a word unquoted")
  (ok (equal '(("a" 0 1 nil) ("b c" 2 6 t)) (word-fields "a \"b c" :windows))
      "an open quote runs to the end"))

(deftest words-agree-with-parse
  (dolist (case '(("x 'y z' \"\"" :posix) ("a\\\\\"b c\" d" :windows) ("" :posix)))
    (destructuring-bind (string syntax) case
      (ok (equal (pcl string :syntax syntax)
                 (mapcar #'process-protocol:command-line-word-text (words string syntax)))))))

(deftest words-signal-like-parse
  (let ((e (handler-case (progn (words "a 'b" :posix) nil)
             (process-protocol:command-line-syntax-error (e) e))))
    (ok (eql 2 (and e (process-protocol:command-line-syntax-error-position e))))))

(deftest reports-name-a-quoted-program
  ;; #56: condition reports read the program with the command-line rules.
  (flet ((report (command)
           (princ-to-string (make-condition 'process-protocol:process-timeout-error
                                            :command command :timeout 1))))
    (let ((r (report "\"/opt/my app/x\" --token s3cret")))
      (ok (search "/opt/my app/x" r) "the whole quoted program path")
      (ng (search "s3cret" r) "never the arguments"))
    (ok (search ": prog" (report "   prog --token s3cret")) "leading blanks start no word")
    (let ((r (report "'open --token s3cret")))
      (ng (search "s3cret" r) "an unparsable string: up to the first blank"))
    (ok (search ": /bin/x a" (report '("/bin/x a" "--token" "s3cret")))
        "a list: its first element as is")))

;;; :resolve-program (CreateProcess search for an unquoted program path)
