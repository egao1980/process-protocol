;;; Miser: MISER-FFI is a module shipped with Miser (setenv / unsetenv in
;;; environment.lisp). REQUIRE, not an ASDF dependency: nothing to resolve.
#+miser
(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "miser-ffi"))

(defpackage #:process-protocol
  (:use #:cl)
  (:nicknames #:stack-process)
  (:export #:process-error
           #:process-error-message
           #:process-error-command
           #:process-error-cause
           #:process-timeout-error
           #:process-timeout-error-timeout
           #:process-timeout-error-process
           #:process-signal-error
           #:process-signal-error-signum
           #:process-group-error
           #:process-group-error-process
           #:environment-unsupported-error
           #:environment-unsupported-error-name
           #:environment-unsupported-error-operation
           #:environment-unsupported-error-reason

           #:process-backend
           #:*process-backend*
           #:process-handle

           #:backend-run
           #:backend-launch
           #:process-wait
           #:process-kill
           #:process-alive-p
           #:process-stdin
           #:process-stdout
           #:process-stderr
           #:process-exit-code
           #:process-pid
           #:backend-supports-p

           #:run
           #:launch
           #:wait
           #:kill
           #:alive-p
           #:stdin
           #:stdout
           #:stderr
           #:exit-code
           #:pid
           #:supports-p

           #:octet-vector
           #:windows-p
           #:merge-environment
           #:environment-strings
           #:environment-variable
           #:unset-environment-variable
           #:lisp-home
           #:fresh-image-command
           #:use-lisp-runtime
           #:lisp-runtime
           #:normalize-capture
           #:normalize-element-type

           #:signal-number
           #:signal-name
           #:valid-signals
           #:set-signal
           #:get-signal
           #:raise-signal
           #:+signal-mapped-exception-mask+
           #:exception-ports
           #:inherited-exception-ports
           #:reset-inherited-exception-ports
           #:signals-supported-p
           #:add-exit-hook
           #:remove-exit-hook
           #:exit-hooks
           #:exit-hooks-supported-p
           #:user-interrupt
           #:user-interrupt-supported-p
           #:parse-command-line
           #:command-line-syntax-error
           #:command-line-syntax-error-string
           #:command-line-syntax-error-position
           #:command-line-words
           #:command-line-word
           #:command-line-word-text
           #:command-line-word-start
           #:command-line-word-end
           #:command-line-word-quoted-p
           #:process-not-supported
           #:process-send-signal
           #:environment
           #:default-external-format
           #:signal-pid
           #:pid-alive-p
           #:open-url
           #:*url-opener*
           #:find-url-opener
           #:url-refused
           #:url-refused-scheme
           #:url-refused-reason
           #:url-opener-error
           #:url-opener-error-exit-code
           #:find-program))

(in-package #:process-protocol)
