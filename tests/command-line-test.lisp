(in-package #:process-protocol/tests)

;;; parse-command-line: a command string to an argv list (process-protocol#37).
;;; Contract for the brief section "Command lines (0.12.0)" in
;;; cl-stack docs/capabilities/process.md.

(defun pcl (string &rest keys)
  (apply #'process-protocol:parse-command-line string keys))

(defun posix (string &rest keys)
  (apply #'pcl string :syntax :posix :resolve-program nil keys))

(defun win (string &rest keys)
  (apply #'pcl string :syntax :windows :resolve-program nil keys))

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
    (ok (equal (pcl text :resolve-program nil)
               (pcl text :resolve-program nil
                         :syntax (if (process-protocol:windows-p) :windows :posix))))))

(deftest bad-arguments
  (ok (signals (pcl 42) 'type-error))
  (ok (signals (pcl "a" :syntax :cmd) 'type-error)))

;;; :resolve-program (CreateProcess search for an unquoted program path)

(defvar *cmdline-root* nil)

(defun cmdline-root ()
  "A fresh temporary tree of files whose names hold spaces."
  (or *cmdline-root*
      (let ((root (merge-pathnames
                   (format nil "pp-cmdline-~36R/" (random (expt 36 6) (make-random-state t)))
                   (uiop:temporary-directory))))
        (dolist (rel '("dir with space/prog.exe" "dir with space/plain.exe"
                       "two  spaces/run.exe" "short" "short cut/tool.exe"))
          (let ((path (merge-pathnames rel root)))
            (ensure-directories-exist path)
            (with-open-file (s path :direction :output :if-exists :supersede)
              (write-line "x" s))))
        (setf *cmdline-root* root))))

(defun at (rel)
  "REL under the fixture root, as text with forward slashes."
  (concatenate 'string
               (substitute #\/ #\\ (uiop:native-namestring (cmdline-root)))
               rel))

(defun resolve (string &rest keys)
  (apply #'pcl string :syntax :posix :resolve-program t keys))

(deftest resolve-program-with-spaces
  (ok (equal (list (at "dir with space/prog.exe") "--flag" "x y")
             (resolve (format nil "~A --flag 'x y'" (at "dir with space/prog.exe")))))
  (ok (equal (list (at "two  spaces/run.exe") "a")
             (resolve (format nil "~A a" (at "two  spaces/run.exe"))))
      "the program keeps its own whitespace")
  (ok (equal (list (at "dir with space/prog.exe"))
             (resolve (at "dir with space/prog.exe")))))

(deftest resolve-shortest-first
  (ok (equal (list (at "short") "cut/tool.exe")
             (resolve (at "short cut/tool.exe")))
      "an existing shorter file wins, as in CreateProcess"))

(deftest resolve-files-only
  (let ((argv (resolve (at "dir with space"))))
    (ok (equal '("with" "space") (last argv 2)) "a directory is not a program")))

(deftest resolve-relative-to-directory
  (ok (equal '("dir with space/prog.exe" "a")
             (resolve "dir with space/prog.exe a" :directory (cmdline-root))))
  (ok (equal '("dir" "with" "space/prog.exe" "a")
             (let ((*default-pathname-defaults* (uiop:temporary-directory)))
               (resolve "dir with space/prog.exe a")))
      "without :directory, relative to *default-pathname-defaults*"))

(deftest resolve-stops-at-quoted-words
  (ok (equal (list (at "dir") "with" "space/prog.exe")
             (resolve (format nil "'~A' with space/prog.exe" (at "dir"))))
      "a quoted first word is never extended")
  (ok (equal '("with" "space/prog.exe")
             (last (resolve (format nil "~A with 'space'/prog.exe" (at "dir"))) 2))
      "words from the first quoted one on are not candidates"))

(deftest resolve-no-match-leaves-words
  (ok (equal '("nosuch-cmdline-prog" "here" "x") (resolve "nosuch-cmdline-prog here x")))
  (ok (equal '("echo" "*" "?" "[a]" "**/x") (resolve "echo * ? [a] **/x"))
      "wildcard characters are names, never an error"))

(deftest resolve-off
  (ok (equal '("dir" "with" "space/prog.exe")
             (last (pcl (at "dir with space/prog.exe") :syntax :posix :resolve-program nil) 3))))

(deftest resolve-windows-exe-suffix
  (if (process-protocol:windows-p)
      (ok (equal (list (at "dir with space/plain") "arg")
                 (resolve (format nil "~A arg" (at "dir with space/plain"))))
          "on Windows a candidate also matches with .exe added; the text stays as written")
      (ok (equal '("space/plain" "arg")
                 (last (resolve (format nil "~A arg" (at "dir with space/plain"))) 2))
          "elsewhere no suffix is added")))

(deftest resolve-default-follows-platform
  (let ((argv (pcl (format nil "~A x" (at "dir with space/prog.exe")))))
    (if (process-protocol:windows-p)
        (ok (equal (list (at "dir with space/prog.exe") "x") argv))
        (ok (equal '("space/prog.exe" "x") (last argv 2))))))
