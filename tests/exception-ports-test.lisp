(in-package #:process-protocol/tests)

;;; RESET-INHERITED-EXCEPTION-PORTS: a Mach exception port the parent
;;; installed (Zed's crash reporter) must not take the traps SBCL needs as
;;; signals (lisp-mcp#27).

(deftest signal-mapped-exception-mask
  (testing "BAD_ACCESS, BAD_INSTRUCTION, ARITHMETIC and BREAKPOINT are cleared"
    (dolist (bit '(#x02 #x04 #x08 #x40))
      (ok (logtest bit process-protocol:+signal-mapped-exception-mask+))))
  (testing "CRASH, RESOURCE, GUARD and CORPSE_NOTIFY stay with the crash reporter"
    (dolist (bit '(#x400 #x800 #x1000 #x2000))
      (ok (not (logtest bit process-protocol:+signal-mapped-exception-mask+))))))

(deftest reset-runs
  (let ((result (process-protocol:reset-inherited-exception-ports)))
    #+(and sbcl darwin)
    (progn
      (ok (eq t result))
      (ok (null (process-protocol:inherited-exception-ports))))
    #-(and sbcl darwin)
    (progn
      (testing "no-op off SBCL on macOS"
        (ok (null result))
        (ok (null (process-protocol:exception-ports)))
        (ok (null (process-protocol:inherited-exception-ports)))))))

#+(and sbcl darwin)
(progn
  (defun %make-exception-port (task)
    "A new port with receive and send rights (MACH_PORT_RIGHT_RECEIVE,
MACH_MSG_TYPE_MAKE_SEND)."
    (sb-alien:with-alien ((name (sb-alien:unsigned 32) 0))
      (assert (zerop (sb-alien:alien-funcall
                      (sb-alien:extern-alien "mach_port_allocate"
                                             (function sb-alien:int (sb-alien:unsigned 32)
                                                       (sb-alien:unsigned 32)
                                                       (* (sb-alien:unsigned 32))))
                      task 1 (sb-alien:addr name))))
      (assert (zerop (sb-alien:alien-funcall
                      (sb-alien:extern-alien "mach_port_insert_right"
                                             (function sb-alien:int (sb-alien:unsigned 32)
                                                       (sb-alien:unsigned 32)
                                                       (sb-alien:unsigned 32)
                                                       (sb-alien:unsigned 32)))
                      task name name 20)))
      name))

  (defun %destroy-port (task port)
    (sb-alien:alien-funcall
     (sb-alien:extern-alien "mach_port_destroy"
                            (function sb-alien:int (sb-alien:unsigned 32) (sb-alien:unsigned 32)))
     task port)))

#+(and sbcl darwin)
(deftest reset-clears-an-inherited-port
  ;; A port for EXC_SOFTWARE (#x20), which SBCL never raises, stands in for
  ;; the parent's: one for EXC_BREAKPOINT would hang this image on its next
  ;; trap.
  (let* ((task (process-protocol::%mach-task-self))
         (port (%make-exception-port task))
         (none process-protocol::+thread-state-none+))
    (unwind-protect
         (progn
           (ok (zerop (process-protocol::%task-set-exception-ports task #x20 port 1 none)))
           (ok (find port (process-protocol:inherited-exception-ports) :key #'second))
           (ok (process-protocol:reset-inherited-exception-ports))
           (ok (null (process-protocol:inherited-exception-ports))))
      (process-protocol::%task-set-exception-ports task #x20 0 1 none)
      (%destroy-port task port))))
