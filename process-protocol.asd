(defsystem "process-protocol"
  :version "0.20.0"
  :description "CLOS subprocess protocol for cl-stack (run/launch/wait/kill + process groups + signal)"
  :author "Nikolai Matiushev"
  :license "MIT"
  :depends-on ("uiop" (:version "concurrency-protocol" "0.2.0") (:version "locale-protocol" "0.2.0"))

  :serial t
  :pathname "src"
  :components ((:file "package")
               (:file "conditions")
               (:file "command-line")
               (:file "options")
               (:file "environment")
               (:file "runtime")
               (:file "protocol")
               (:file "signals")
               (:file "exception-ports")
               (:file "exit")
               (:file "find-program")
               (:file "open-url"))
  :in-order-to ((test-op (test-op "process-protocol/tests"))))

(defsystem "process-protocol/tests"
  :depends-on ("process-protocol" (:version "rove" "0.15.1") (:version "rove-fixtures" "0.1.2") (:version "locale-protocol" "0.2.0") "uiop")
  :pathname "tests"
  :serial t
  :components ((:file "package")
               (:file "protocol-test")
               (:file "options-test")
               (:file "environment-test")
               (:file "signal-test")
               (:file "tree-test")
               (:file "exception-ports-test")
               (:file "exit-test")
               (:file "find-program-test")
               (:file "open-url-test")
               (:file "command-line-test")
               (:file "runtime-test")
               (:file "runtime-explicit-test")
               (:file "encoding-default-test"))
  :perform (test-op (o c)
                    (unless (symbol-call :rove :run c)
                      (error "tests failed for ~A" (component-name c)))))
