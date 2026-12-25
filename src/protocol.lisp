(in-package #:process-protocol)

;;; Python subprocess / Java ProcessBuilder / UIOP — CLOS protocol only.
;;; RPC framing lives in rpc-protocol.

(defclass process-backend () ())

(defvar *process-backend* nil)

(defclass process-handle ()
  ()
  (:documentation "Opaque handle from LAUNCH. Backends subclass."))

(defun %ensure-backend (&optional (backend *process-backend*))
  (or backend
      (error 'process-error
             :message "*process-backend* is nil — load process-backend-uiop")))

(defgeneric backend-run (backend command &key input output error-output error
                                           directory env env-mode timeout
                                           discard-stderr shell external-format
                                           process-group &allow-other-keys)
  (:documentation "Sync run. → (values exit-code stdout stderr truncated).
COMMAND is a list of strings (preferred) or a string with :SHELL T. A list
with :SHELL T signals PROCESS-ERROR: joining it into one shell line would let
shell syntax inside an element run (egao1980/process-backend-uiop#39).

INPUT: NIL (no input), a string (encoded with EXTERNAL-FORMAT), an octet
vector (written as is), a pathname (the file), or an input stream (copied).
OUTPUT / ERROR-OUTPUT: :OCTETS (default) → exact bytes, an OCTET-VECTOR, never
decoded; :STRING → decoded with EXTERNAL-FORMAT; NIL → discarded (empty
OCTET-VECTOR). (UNSIGNED-BYTE 8) and CHARACTER are accepted for :OCTETS and
:STRING (see NORMALIZE-CAPTURE). ERROR is the 0.2 name of ERROR-OUTPUT;
DISCARD-STDERR T means ERROR-OUTPUT NIL.
:INHERIT (INPUT, OUTPUT, ERROR-OUTPUT; 0.15.0): the child uses this process's
own stdin / stdout / stderr as they are, so a terminal stays a terminal (an
$EDITOR, a pager). Nothing is captured: that stream's value is NIL. Only a
backend with BACKEND-SUPPORTS-P :INHERIT-STDIO takes it; NORMALIZE-CAPTURE
refuses it, so an older backend signals PROCESS-ERROR instead of capturing.
EXTERNAL-FORMAT: encoding for string INPUT / :STRING capture. Left out, the
backend uses (DEFAULT-EXTERNAL-FORMAT), the current locale's :ENCODING, read at
the call; an explicit value wins. The backend maps the IANA keyword to its own
external format through encoding-protocol. :OCTETS capture and octet INPUT are
never decoded. Line ends pass through untranslated. The child's LANG / LC_ALL
are not read or changed.
ENV / ENV-MODE: see MERGE-ENVIRONMENT. ENV entries are (name . value) or
\"NAME=VALUE\"; :MERGE (default) adds to the inherited environment, NIL value
unsets; :REPLACE gives the child exactly ENV. Program lookup uses the parent's
PATH.
TIMEOUT: seconds (real) or NIL. When it expires the backend signals
PROCESS-TIMEOUT-ERROR (command, timeout, process handle) with a CONTINUE
restart that waits another TIMEOUT seconds. Leaving BACKEND-RUN any other way
kills the child (the whole process tree with :PROCESS-GROUP T\).
PROCESS-GROUP: as BACKEND-LAUNCH.
OUTPUT-LIMIT: NIL (default, no limit) or a non-negative integer: at most that
many bytes are kept per captured stream (before decoding). Past it the backend
stops reading that stream and closes its end of the pipe, so the child gets
SIGPIPE / EPIPE on its next write (as with `| head -c N`); a backend that
captures through files keeps only the first OUTPUT-LIMIT bytes. Memory stays
bounded; pair it with TIMEOUT to bound the time. :STRING capture decodes the
kept bytes leniently at the cut (a split character is dropped).
TRUNCATED (fourth value): NIL, or a list of :OUTPUT and / or :ERROR-OUTPUT
for the streams that were cut. BACKEND-SUPPORTS-P :OUTPUT-LIMIT tells whether a
backend honours OUTPUT-LIMIT.

The lambda list names the 0.9 keywords and &ALLOW-OTHER-KEYS. Keywords added
later (OUTPUT-LIMIT) are not named there, so a 0.9 method stays congruent and an
image that holds one can load this version (ECL refuses non-congruent methods).
Such a method ignores OUTPUT-LIMIT; its backend does not claim :OUTPUT-LIMIT."))

(defgeneric backend-launch (backend command &key input output error-output error
                                              directory env env-mode shell
                                              element-type external-format
                                              process-group &allow-other-keys)
  (:documentation "Async spawn → PROCESS-HANDLE.
INPUT / OUTPUT / ERROR-OUTPUT: NIL → :STREAM (a pipe, see PROCESS-STDIN /
PROCESS-STDOUT / PROCESS-STDERR), or a pathname, :OUTPUT (error-output only),
:INTERACTIVE, as UIOP:LAUNCH-PROGRAM. ERROR is the 0.2 name of ERROR-OUTPUT.
:INHERIT (0.15.0): this process's own stream as it is (a terminal stays a
terminal), the portable name for UIOP's :INTERACTIVE; that PROCESS-STD* reader
is NIL. Needs BACKEND-SUPPORTS-P :INHERIT-STDIO, as in BACKEND-RUN.
ELEMENT-TYPE: CHARACTER (default) or :OCTETS / (UNSIGNED-BYTE 8) → the pipe
streams accept READ-BYTE / WRITE-BYTE / READ-SEQUENCE / WRITE-SEQUENCE on
octet vectors with no decoding (they may also be bivalent, e.g. SBCL).
EXTERNAL-FORMAT applies to character streams. Left out, the backend uses
(DEFAULT-EXTERNAL-FORMAT) read at the call; an explicit value wins; octet pipes
are unaffected; line ends pass through untranslated (see BACKEND-RUN).
ENV / ENV-MODE: as BACKEND-RUN.
PROCESS-GROUP: NIL (default, the 0.3 behaviour) or T → start the child so that
PROCESS-KILL :TREE T reaches it and every descendant (see PROCESS-KILL). On
Unix the child leads a new process group (setpgid), so a group kill reaches
grandchildren such as the jobs of sh -c 'a & b'. A backend that cannot do this
(BACKEND-SUPPORTS-P :PROCESS-GROUP is NIL), or a combination it cannot honour
\(e.g. stdin inherited from a terminal), signals PROCESS-GROUP-ERROR instead of
silently launching a lone child."))

(defgeneric process-wait (handle &key timeout &allow-other-keys)
  (:documentation "Block until exit. → exit-code.
TIMEOUT seconds → PROCESS-TIMEOUT-ERROR with a CONTINUE restart that waits
another TIMEOUT seconds. The child is not killed: the caller owns the handle."))

(defgeneric process-kill (handle &key force tree &allow-other-keys)
  (:documentation "Stop the process. → T.
FORCE NIL asks politely (SIGTERM; Windows: taskkill without /F, which console
programs ignore); FORCE T cannot be refused (SIGKILL / TerminateProcess).
TREE NIL (default) signals the direct child only: its descendants survive.
TREE T stops the child and its descendants. The handle must come from LAUNCH
or RUN with :PROCESS-GROUP T; otherwise PROCESS-GROUP-ERROR, with a CONTINUE
restart that kills the direct child only. Unix: the signal goes to the
child's process group (killpg), even after the child itself exited, so
grandchildren still in the group are reached; a descendant that moved to
another group or session (setsid, a pty) is not. Windows: always forced. A job
object assigned at launch reaches every descendant, also after the child
exited (process-backend-uiop on SBCL); taskkill /T /F /PID walks parent pids
at kill time and misses descendants whose parent already exited, which
includes programs exec'd by an MSYS / Cygwin shell. Killing an exited process
is not an error, and signals nothing: once the child is reaped its pid may
belong to another process. TREE T after the child was reaped signals the group
only when it still had members at the reap (egao1980/process-backend-uiop#40)."))

(defgeneric process-send-signal (handle signum &key tree &allow-other-keys)
  (:documentation "Send the numeric signal SIGNUM (as returned by SIGNAL-NUMBER)
to the child process behind HANDLE. → T.
TREE NIL (default) signals the direct child only. TREE T targets the process
group created at launch: on Unix killpg of the child's group, even after the
child exited; a handle launched without :PROCESS-GROUP T signals
PROCESS-GROUP-ERROR with a CONTINUE restart that sends the same signal to the
direct child only. On Windows child signal delivery is currently unsupported (UIOP/SBCL cannot
start a child in a new console process group yet, process-backend-uiop#45);
Ctrl+C cannot be targeted either. Unsupported delivery signals
PROCESS-NOT-SUPPORTED. The default
method signals PROCESS-NOT-SUPPORTED; backends implement this operation
separately so older backends that ignore extra keywords to PROCESS-KILL never
receive an explicit signal. Explicit signals never fall back to termination.")
  (:method ((handle process-handle) signum &key tree &allow-other-keys)
    (declare (ignore handle signum tree))
    (error 'process-not-supported
           :message "Child signal delivery is unsupported")))

(defgeneric process-alive-p (handle))

(defgeneric process-stdin (handle)
  (:documentation "Writable stream or NIL."))

(defgeneric process-stdout (handle)
  (:documentation "Readable stream or NIL."))

(defgeneric process-stderr (handle)
  (:documentation "Readable stream or NIL."))

(defgeneric process-exit-code (handle)
  (:documentation "Exit code if finished, else NIL."))

(defgeneric process-pid (handle)
  (:documentation "The OS process id of the direct child (a positive integer), or NIL
when the backend cannot tell (BACKEND-SUPPORTS-P :PID is NIL). On Unix with
:PROCESS-GROUP T it is also the process group id. Stays the same after exit.")
  (:method ((handle process-handle))
    nil))

(defgeneric backend-supports-p (backend capability)
  (:documentation "True when BACKEND implements CAPABILITY (a keyword) on this
implementation / platform. Unknown capabilities are NIL. Defined:
  :PROCESS-GROUP  LAUNCH / RUN accept :PROCESS-GROUP T and KILL :TREE T stops
                  the descendants (see PROCESS-KILL).
  :PID            PROCESS-PID returns the OS pid.
  :OUTPUT-LIMIT   RUN honours :OUTPUT-LIMIT (see BACKEND-RUN).
  :INHERIT-STDIO  RUN / LAUNCH accept :INHERIT for :INPUT, :OUTPUT and
                  :ERROR-OUTPUT: the child gets this process's own stream
                  (see BACKEND-RUN).

Rule for new options: the backend generics' lambda lists are frozen at
0.10.1. Every one with &KEY ends in &ALLOW-OTHER-KEYS; a later keyword is not
named there (that would make older backend methods non-congruent and stop
them loading), it reaches older methods unused, and a backend that honours it
says so with a capability here.")
  (:method ((backend process-backend) capability)
    (declare (ignore capability))
    nil))

(defun %without-backend (keys)
  "KEYS (a plist) without any :BACKEND entry, repeated ones included."
  (loop for (k v) on keys by #'cddr
        unless (eq k :backend) collect k and collect v))

;;; Keywords RUN / LAUNCH take (#63). The generics keep &ALLOW-OTHER-KEYS for
;;; method congruence, so the facade is where a misspelt option is caught.

(defparameter *run-keywords*
  '(:backend :input :output :error-output :error :directory :env :env-mode :timeout
    :discard-stderr :shell :external-format :process-group :output-limit))

(defparameter *launch-keywords*
  '(:backend :input :output :error-output :error :directory :env :env-mode :shell
    :element-type :external-format :process-group))

(defun %check-keywords (operation command keys known)
  "Signal PROCESS-ERROR when the plist KEYS holds a keyword not in KNOWN."
  (loop for key in keys by #'cddr
        unless (member key known)
          do (error 'process-error
                    :command command
                    :message (format nil "~a: unknown keyword ~s — want one of ~{~s~^ ~}"
                                     operation key known))))

(defun run (command &rest keys &key (backend *process-backend*) &allow-other-keys)
  (%check-keywords "run" command keys *run-keywords*)
  (apply #'backend-run (%ensure-backend backend) command (%without-backend keys)))

(defun launch (command &rest keys &key (backend *process-backend*) &allow-other-keys)
  (%check-keywords "launch" command keys *launch-keywords*)
  (apply #'backend-launch (%ensure-backend backend) command (%without-backend keys)))

(defun wait (handle &rest keys &key timeout &allow-other-keys)
  "PROCESS-WAIT on HANDLE. :TIMEOUT and any later keyword go through as given."
  (declare (ignore timeout))
  (apply #'process-wait handle keys))

(defun kill (handle &key force tree ((:signal designator) nil))
  "Stop the child, or send an explicit signal to it.
With :SIGNAL omitted or NIL, calls PROCESS-KILL with :FORCE and :TREE. With
:FORCE T the stop cannot be refused (SIGKILL / TerminateProcess). With :SIGNAL
supplied as a non-NIL designator, resolves it with SIGNAL-NUMBER and calls
PROCESS-SEND-SIGNAL once with :TREE; :FORCE is ignored and there is no
fallback to termination. SIGNAL-NUMBER accepts a known signal keyword or its
known numeric signum and signals PROCESS-SIGNAL-ERROR (with a USE-VALUE
restart) for an unknown or out-of-range value. The return value is T."
  (if designator
      (progn
        (process-send-signal handle (signal-number designator) :tree tree)
        t)
      (process-kill handle :force force :tree tree)))

(defun alive-p (handle)
  (process-alive-p handle))

(defun stdin (handle) (process-stdin handle))
(defun stdout (handle) (process-stdout handle))
(defun stderr (handle) (process-stderr handle))
(defun exit-code (handle) (process-exit-code handle))
(defun pid (handle) (process-pid handle))

(defun supports-p (capability &key (backend *process-backend*))
  "BACKEND-SUPPORTS-P on BACKEND (default *PROCESS-BACKEND*)."
  (backend-supports-p (%ensure-backend backend) capability))
