(in-package #:process-protocol/tests)

;;; FIND-PROGRAM (#67): directories a/ and b/ on PATH.

(defun call-with-program-directories (function)
  "FUNCTION on two fresh directories, the only ones on PATH (after a relative one)."
  (let ((root (uiop:ensure-directory-pathname
               (merge-pathnames (format nil "find-program-~36r/" (random (expt 36 10) (make-random-state t)))
                                (uiop:temporary-directory))))
        (path (uiop:getenv "PATH")))
    (let ((a (merge-pathnames "a/" root))
          (b (merge-pathnames "b/" root)))
      (unwind-protect
           (progn
             (ensure-directories-exist a)
             (ensure-directories-exist b)
             (setf (process-protocol:environment-variable "PATH")
                   (format nil "~{~a~^~a~}"
                           (list "src" (uiop:inter-directory-separator)
                                 "" (uiop:inter-directory-separator)
                                 (uiop:native-namestring a) (uiop:inter-directory-separator)
                                 (string-right-trim "/\\" (uiop:native-namestring b)))))
             (funcall function a b))
        (setf (process-protocol:environment-variable "PATH") path)
        (uiop:delete-directory-tree root :validate t :if-does-not-exist :ignore)))))

(defun make-program (directory name)
  "An empty file NAME in DIRECTORY. → its native namestring."
  (let ((file (merge-pathnames (uiop:parse-native-namestring name) directory)))
    (with-open-file (s file :direction :output)
      (uiop:native-namestring file))))

(defun %same-file-p (expected found)
  (and found (uiop:pathname-equal (uiop:parse-native-namestring expected)
                                  (uiop:parse-native-namestring found))))

(deftest find-program-takes-the-first-file-on-path
  (call-with-program-directories
   (lambda (a b)
     (let ((exe (if (uiop:os-windows-p) ".exe" "")))
       (ok (null (process-protocol:find-program "tool")))
       (let ((second (make-program b (format nil "tool~a" exe))))
         (ok (%same-file-p second (process-protocol:find-program "tool")))
         (ensure-directories-exist (merge-pathnames (format nil "tool~a/" exe) a))
         (ok (%same-file-p second (process-protocol:find-program "tool"))
             "a directory of that name is skipped")
         (let ((first (make-program a (format nil "other~a" exe))))
           (make-program b (format nil "other~a" exe))
           (ok (%same-file-p first (process-protocol:find-program "other")))))))))

(deftest find-program-keeps-a-type
  (call-with-program-directories
   (lambda (a b)
     (declare (ignore b))
     (let ((file (make-program a "tool.exe")))
       (ok (%same-file-p file (process-protocol:find-program "tool.exe")))))))

(deftest find-program-with-a-directory-is-that-file
  (call-with-program-directories
   (lambda (a b)
     (declare (ignore b))
     (let ((file (make-program a "tool.exe")))
       (ok (%same-file-p file (process-protocol:find-program file)))
       (ok (null (process-protocol:find-program (concatenate 'string file ".none"))))
       (ok (null (process-protocol:find-program (uiop:native-namestring a))) "a directory")))))

(deftest find-program-ignores-relative-directories
  (call-with-program-directories
   (lambda (a b)
     (declare (ignore a b))
     (ok (null (process-protocol:find-program "package.lisp")) "src/ is on this PATH")
     (ok (null (process-protocol:find-program ""))))))
