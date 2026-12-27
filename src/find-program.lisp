(in-package #:process-protocol)

(defun find-program (name)
  "The program NAME (a string) as a native namestring, or NIL: the first file of that
name in a directory of PATH, in PATH's order. On Windows a NAME without a type gets
.exe. Only the absolute directories of PATH count, so nothing in the current directory
is found by accident. A NAME with a directory is not looked up: the answer is that
file, if there is one."
  (check-type name string)
  (flet ((file (path)
           (let ((pathname (uiop:parse-native-namestring path)))
             (and (uiop:file-exists-p pathname)
                  (uiop:native-namestring pathname)))))
    (cond ((string= "" name) nil)
          ((find-if (lambda (c) (or (char= c #\/) (and (windows-p) (find c "\\:")))) name)
           (file name))
          (t
           (let ((name (if (and (windows-p) (not (find #\. name :start 1)))
                           (concatenate 'string name ".exe")
                           name)))
             (loop for directory in (uiop:split-string
                                     (or (environment-variable "PATH") "")
                                     :separator (string (uiop:inter-directory-separator)))
                   for found = (and (plusp (length directory))
                                    (uiop:absolute-pathname-p
                                     (uiop:parse-native-namestring directory))
                                    (file (concatenate 'string
                                                       (string-right-trim (if (windows-p) "/\\" "/")
                                                                          directory)
                                                       (if (windows-p) "\\" "/")
                                                       name)))
                   when found
                     return found))))))
