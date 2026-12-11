(in-package #:process-protocol)

;;; Inherited Mach exception ports (macOS, lisp-mcp#27, #53).
;;;
;;; SBCL gets its hardware traps as BSD signals: brk → SIGTRAP (pending
;;; interrupts at the end of pseudo-atomic sections, internal errors,
;;; breakpoints), SIGSEGV / SIGBUS, SIGILL, SIGFPE. The kernel makes those
;;; signals only when no Mach exception port takes the exception, and task
;;; exception ports survive fork and exec. A parent with an in-process crash
;;; reporter (Zed) hands its port to what it spawns; that handler swallows
;;; the child's EXC_BREAKPOINT, the thread resumes at the same brk and the
;;; image spins at full CPU.
;;;
;;; RESET-INHERITED-EXCEPTION-PORTS clears the ports for the exception types
;;; the kernel maps to signals. EXC_CRASH, EXC_RESOURCE, EXC_GUARD and
;;; EXC_CORPSE_NOTIFY stay with the system crash reporter. Children inherit
;;; the cleared ports. sb-alien only: no CFFI dependency.

(defconstant +signal-mapped-exception-mask+ #x7e
  "EXC_MASK_BAD_ACCESS, _BAD_INSTRUCTION, _ARITHMETIC, _EMULATION, _SOFTWARE and
_BREAKPOINT: the Mach exceptions the kernel turns into the signals SBCL handles.")

(defconstant +exception-default+ 1
  "EXCEPTION_DEFAULT, the behavior passed with MACH_PORT_NULL.")

(defconstant +thread-state-none+ #+arm64 5 #-arm64 13
  "THREAD_STATE_NONE for this architecture.")

#+(and sbcl darwin)
(progn
  (defun %mach-task-self ()
    (sb-alien:extern-alien "mach_task_self_" (sb-alien:unsigned 32)))

  (defun %task-set-exception-ports (task mask port behavior flavor)
    "task_set_exception_ports(2): a kern_return_t, 0 on success."
    (sb-alien:alien-funcall
     (sb-alien:extern-alien "task_set_exception_ports"
                            (function sb-alien:int (sb-alien:unsigned 32) (sb-alien:unsigned 32)
                                      (sb-alien:unsigned 32) sb-alien:int sb-alien:int))
     task mask port behavior flavor)))

(defun exception-ports (&optional (mask +signal-mapped-exception-mask+))
  "This task's Mach exception ports for MASK: a list of (MASK PORT BEHAVIOR), one
per distinct handler, PORT 0 for none. NIL off SBCL on macOS or when the call
fails."
  (declare (ignorable mask))
  #+(and sbcl darwin)
  (ignore-errors
   (sb-alien:with-alien ((masks (array (sb-alien:unsigned 32) 32))
                         (count (sb-alien:unsigned 32) 32)
                         (ports (array (sb-alien:unsigned 32) 32))
                         (behaviors (array (sb-alien:unsigned 32) 32))
                         (flavors (array sb-alien:int 32)))
     (when (zerop (sb-alien:alien-funcall
                   (sb-alien:extern-alien "task_get_exception_ports"
                                          (function sb-alien:int (sb-alien:unsigned 32)
                                                    (sb-alien:unsigned 32)
                                                    (* (sb-alien:unsigned 32))
                                                    (* (sb-alien:unsigned 32))
                                                    (* (sb-alien:unsigned 32))
                                                    (* (sb-alien:unsigned 32))
                                                    (* sb-alien:int)))
                   (%mach-task-self) mask
                   (sb-alien:addr (sb-alien:deref masks 0))
                   (sb-alien:addr count)
                   (sb-alien:addr (sb-alien:deref ports 0))
                   (sb-alien:addr (sb-alien:deref behaviors 0))
                   (sb-alien:addr (sb-alien:deref flavors 0))))
       (loop for i below (min count 32)
             collect (list (sb-alien:deref masks i)
                           (sb-alien:deref ports i)
                           (sb-alien:deref behaviors i))))))
  #-(and sbcl darwin) nil)

(defun inherited-exception-ports ()
  "The handlers installed for +SIGNAL-MAPPED-EXCEPTION-MASK+: the entries of
EXCEPTION-PORTS that have a port. NIL when there are none, and off SBCL on macOS."
  (remove 0 (exception-ports) :key #'second))

(defun reset-inherited-exception-ports ()
  "Clear this task's Mach exception ports for +SIGNAL-MAPPED-EXCEPTION-MASK+, so
those traps reach SBCL as signals whatever the parent installed. An inherited
port (Zed's crash reporter) otherwise swallows SBCL's brk traps and the image
spins (lisp-mcp#27). Call it first thing in MAIN; children inherit the cleared
ports. → T when the ports were cleared; NIL off SBCL on macOS or on failure."
  #+(and sbcl darwin)
  (ignore-errors
   (zerop (%task-set-exception-ports (%mach-task-self) +signal-mapped-exception-mask+
                                     0 +exception-default+ +thread-state-none+)))
  #-(and sbcl darwin) nil)
