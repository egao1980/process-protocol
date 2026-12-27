# process-protocol

Lispy **CLOS** subprocess API for [cl-stack](https://github.com/egao1980/cl-stack) — `run` / `launch` / `wait` / `kill` plus Python-`signal` handlers (`set-signal` / `raise-signal`).

Windows ships in 0.2.0 (`:int` `:term` `:break` `:abrt`): handlers are in-process (SBCL has no `enable-interrupt` there). Unix uses OS signals.

| System | Role | Repo |
|--------|------|------|
| `process-protocol` (`stack-process`) | Protocol / API | this repo |
| `process-backend-uiop` | Default backend (UIOP) | [`egao1980/process-backend-uiop`](https://github.com/egao1980/process-backend-uiop) |

RPC framing is **not** here — see [`rpc-protocol`](https://github.com/egao1980/rpc-protocol).

```lisp
(asdf:load-system "process-backend-uiop")

(multiple-value-bind (code out err)
    (stack-process:run '("echo" "hi"))
  (declare (ignore err))
  (list code out))
```

## Options (0.3.0)

| Key | Meaning |
|-----|---------|
| `:env` | List of `("NAME" . "value")` or `"NAME=value"`. Added to the inherited environment; a `NIL` value unsets. Names are case-insensitive on Windows. |
| `:env-mode` | `:merge` (default) or `:replace` (the child sees `:env` only). Program lookup uses the parent's `PATH`. `merge-environment` is the reference. |
| `:output` / `:error-output` (`run`) | `:octets` (default): exact bytes, never decoded. `:string`: decoded with `:external-format` (default `(default-external-format)`, the current locale's encoding, read at the call; line ends are not translated). `NIL`: discarded. `:error` and `:discard-stderr` still work. |
| `:input` (`run`) | String (encoded with `:external-format`, same default), octet vector (as is), pathname, or input stream. |
| `:element-type` (`launch`) | `character` (default) or `:octets` — pipe streams take `read-byte` / `read-sequence` / `write-sequence` on octet vectors. |
| `:timeout` (`run`, `wait`) | Seconds. Expiry signals `process-timeout-error` (`process-error-command`, `process-timeout-error-timeout`, `process-timeout-error-process`) with a `continue` restart that waits another `:timeout` seconds. `run` kills the child when control leaves it any other way; `wait` leaves it alive. |
| `:output-limit` (`run`, 0.10.0) | Bytes kept per captured stream, or `nil` (default, no limit). Past it the backend closes its end of the pipe: the child gets SIGPIPE / EPIPE, as with `| head -c N`. The fourth value of `run` lists the streams that were cut (`:output`, `:error-output`), or `nil`. `supports-p :output-limit` tells whether a backend honours it. |
| `:shell t` (`run`, `launch`) | The command must be a string. A list with `:shell t` signals `process-error` (0.10.0): joining it would let shell syntax inside an element run. |
| `:inherit` (`:input`, `:output`, `:error-output`; `run`, `launch`; 0.15.0) | The child uses this process's own stdin / stdout / stderr as they are: a terminal stays a terminal (an `$EDITOR`, a pager). Nothing is captured (`run` returns `nil` for that stream, the `launch` handle's stream reader is `nil`). Only backends with `supports-p :inherit-stdio`; others refuse it (`run`: `process-error`). The backend half is process-backend-uiop work. |

A keyword not in this table (or `:backend`) is a `process-error` from `run` / `launch` (0.18.0, #63): `:stdout` is refused, not ignored.

Backend failures are `process-error`; a wrapped implementation condition is in `process-error-cause`. Condition reports name the program only, never its arguments (they may hold tokens); the full command is in `process-error-command`.

```lisp
(stack-process:run '("git" "cat-file" "blob" "HEAD:logo.png")
                   :env '(("LC_ALL" . "C") ("GIT_TERMINAL_PROMPT" . "0"))
                   :timeout 30)
;; → 0, #(137 80 78 71 …), #()

(handler-bind ((stack-process:process-timeout-error #'continue)) ; keep waiting
  (stack-process:run '("make") :timeout 60))
```

## Find a program (0.20.0)

```lisp
(stack-process:find-program "git")            ; → "/usr/bin/git", or NIL
```

The first file of that name in `PATH` (absolute directories only, a directory of that name is skipped), as a native namestring. On Windows a name without a type gets `.exe`. A name with a directory is not looked up: that file, or `NIL`.

## Open a URL in the default browser (0.19.0)

```lisp
(stack-process:open-url "http://127.0.0.1:8080/")        ; → T
(stack-process:open-url "mailto:a@example.org" :schemes '("mailto"))
```

- The URL is one argument of the system's program and never goes through a shell: `rundll32 url.dll,FileProtocolHandler` on Windows, `/usr/bin/open` on macOS, the `xdg-open` on `PATH` elsewhere. `find-url-opener` names it.
- Only `http` and `https`, unless `:schemes` lists others. Another scheme, no scheme, no host, or a character RFC 3986 does not allow (space, quote, backslash, control, non-ASCII): `url-refused` (`url-refused-scheme`, `url-refused-reason` `:scheme` / `:syntax`), before anything runs.
- No program, one that does not start, or a non-zero exit within `:timeout` (5 s): `url-opener-error` (`url-opener-error-exit-code`, `process-error-cause`) with `use-value`, which takes another opener.
- `*url-opener*`: a program, a list with its arguments, or a function of the URL. Bind it in tests so that no browser opens.
- Reports never hold the URL. The command line does: other users of the machine can read it, so no long-lived token belongs in it.

## Text encoding (0.17.0)

```lisp
(stack-process:default-external-format)            ; → :utf-8
(locale-protocol:with-locale-parameters (:encoding :euc-jp)
  (stack-process:default-external-format))         ; → :euc-jp
(stack-process:default-external-format ja-locale)  ; explicit locale
```

- `default-external-format &optional locale` → the locale's `:encoding` ([locale-protocol](https://github.com/egao1980/locale-protocol)), an IANA keyword, unchanged. Read at each call.
- A backend uses it when `:external-format` is left out (was: `:utf-8`). An explicit `:external-format` wins. `:octets` capture and octet pipes are unaffected.
- The backend maps the keyword to its Lisp's external format through encoding-protocol. One it cannot use is its `process-error`.
- Line ends pass through as the child writes them.
- The child's `LANG` / `LC_ALL` are not read or changed.

## Send a signal to a child (0.13.0)

```lisp
(stack-process:kill handle :signal :int)
(stack-process:kill handle :signal :cont :tree t)
```

An explicit, non-NIL `:signal` takes precedence over `:force`. It accepts the
names and numbers understood by `signal-number`, including the `use-value`
restart for an unknown name and for an out-of-range or unknown number.
Omitting `:signal` or passing `:signal nil` keeps the existing termination
behavior (`process-kill` with `:force` and `:tree`). The return value is T.

On Unix `:tree t` targets the process group created at launch. Without
a group, `process-group-error` offers `continue` to send the same signal
just to the child. On Windows child signal delivery is not supported yet:
UIOP/SBCL cannot start a child in a new console process group
(`process-backend-uiop#45`), so `process-send-signal` / `kill :signal` signals
`process-not-supported` (a subtype of `process-error`), and Ctrl+C cannot be
targeted. An explicit signal never falls back to termination.

Backends implement `(process-send-signal handle signum &key tree &allow-other-keys)`
with a numeric signal. Its default method signals `process-not-supported`.
This separate operation protects callers using older backends that ignore
extra keywords to `process-kill`. Keep all published generic functions unchanged.

## Signal a pid you hold no handle for (0.18.0)

```lisp
(let ((pid (parse-integer (uiop:read-file-line "server.pid"))))
  (when (stack-process:pid-alive-p pid)
    (stack-process:signal-pid pid :term)))   ; → T sent, NIL no such process
```

- `signal-pid pid signal`: `signal` as `signal-number` (keyword or number). → T when sent, NIL when no process has `pid`. Refused (another user's process): `process-signal-error`. A pid that is not a positive integer: `type-error`.
- `pid-alive-p pid`: true while a process has `pid`, ours or not. A child that exited but was not waited for still counts. Another user's process counts as alive (ECL and Miser give no errno: there it reads as NIL).
- Unix: `kill(2)`. Windows (SBCL): `:term` and `:kill` both `TerminateProcess` with exit code 1, as `kill`; any other signal is `process-not-supported`. ABCL: the JVM's `ProcessHandle`, `:term` / `:kill` only.
- A pid can be reused once its process is gone: for a child you started, keep its handle and use `kill`.

## Process trees (0.4.0)

`kill` reaches the direct child only. A shell command (`sh -c 'sleep 30 & sleep 30'`, `cmd /c "a & b"`) leaves its children running, still holding the output pipes. To stop the whole command:

```lisp
(let ((h (stack-process:launch '("sh" "-c" "make -j8 test") :process-group t)))
  (stack-process:pid h)              ; → 48213 (OS pid; the group id on Unix)
  …
  (stack-process:kill h :tree t))    ; the child and its descendants

(stack-process:run '("sh" "-c" "…") :process-group t :timeout 60)
;; timeout → process-timeout-error; unwinding kills the whole tree
```

| API | Meaning |
|-----|---------|
| `:process-group t` (`launch`, `run`) | Start the child so a tree kill reaches its descendants. Unix: the child leads a new process group. Default `nil` keeps the 0.3 behaviour. A backend that cannot honour it signals `process-group-error` instead of launching a lone child. |
| `kill h :tree t` | Stop the child and its descendants. Unix: `killpg` on the child's group (SIGTERM, or SIGKILL with `:force t`) — reaches grandchildren even after the shell exited; a descendant that left the group (`setsid`, a pty) is not reached. Windows: always forced. A job object assigned at launch reaches every descendant, also after the child exited (`process-backend-uiop` on SBCL). `taskkill /T /F /PID` (the fallback) walks parent pids at kill time and misses orphans whose parent already exited, which includes programs exec'd by an MSYS / Cygwin shell such as Git for Windows `sh`. On a handle launched without `:process-group t`: `process-group-error` with a `continue` restart that kills the direct child only. |
| `pid h` / `process-pid` | OS pid of the direct child (positive integer), or `nil` if the backend cannot tell. |
| `supports-p cap` / `backend-supports-p` | Capability query: `:process-group`, `:pid`, `:output-limit`, `:inherit-stdio`. Unknown capabilities are `nil`. |

Windows job objects: UIOP / SBCL cannot create the child suspended, so the job is assigned right after `CreateProcess`; a grandchild started before that escapes it. The backend uses kernel32 through `sb-alien`, so no native library is needed (egao1980/process-backend-uiop#13).

Backends written for 0.3 must add `process-group` to their `backend-run` / `backend-launch` methods and `tree` to `process-kill` (the generic lambda lists name them).

Backends written for 0.9 keep working: `backend-run` names only the 0.9 keywords plus `&allow-other-keys` (0.10.1), so their methods stay congruent and ignore `:output-limit`. A backend that honours it accepts `output-limit` and says so with `backend-supports-p :output-limit`.

## Backend authors: lambda lists are frozen (0.10.2)

A published backend must keep loading against every later release. A method whose lambda list does not accept every keyword the generic names is not congruent (CLHS 7.6.4): SBCL refuses to load it, ECL refuses to add it. 0.10.0 broke every 0.9 backend that way (#31).

- The backend generics (`backend-run`, `backend-launch`, `process-wait`, `process-kill`, `process-alive-p`, `process-stdin` / `-stdout` / `-stderr`, `process-exit-code`, `process-pid`, `backend-supports-p`) keep their 0.10.1 lambda lists. Each one with `&key` ends in `&allow-other-keys` (0.10.2 added it to `backend-launch`, `process-wait`, `process-kill`).
- A new option is never named in the `defgeneric` and never a new required argument. Callers pass it as a keyword; an older method gets it and ignores it.
- A backend that honours the option names it in its method and says so with a new `backend-supports-p` capability (as `:output-limit`). Callers that depend on it check `supports-p` first.
- `published-backend-method-shapes-load` (tests) keeps one method per generic with the published lambda list: it must load, run, and accept a keyword added later. A new exported generic gets a row there.

## Own environment (0.5.0)

UIOP reads (`getenv`) and sets (`(setf getenv)`, which loads sb-posix on SBCL) but cannot remove a variable. These do all three on SBCL, CCL, ECL, ABCL (and LispWorks), with no contrib:

```lisp
(setf (stack-process:environment-variable "LC_ALL") "C")  ; children inherit it
(stack-process:environment-variable "LC_ALL")             ; → "C"
(stack-process:unset-environment-variable "LC_ALL")       ; → T (NIL when it was not set)
(setf (stack-process:environment-variable "LC_ALL") nil)  ; also removes
```

`environment` (0.15.0) lists the whole environment as `"NAME=VALUE"` strings, the `:base` that `merge-environment` takes. SBCL `sb-ext:posix-environ`, CCL the C `environ`, ECL `ext:environ`, ABCL `System.getenv()`, Miser `miser-sys:environment`; elsewhere `environment-unsupported-error`.

```lisp
(stack-process:merge-environment '(("LC_ALL" . "C")) :base (stack-process:environment))
```

Miser: reads through `miser-sys:getenv` (0.10.3); sets and removes with libc `setenv` / `unsetenv` through Miser's built-in `miser-ffi` module (0.11.0). UIOP and children see the change.

ABCL (0.5.1): `System.getenv()` is an unmodifiable map, but the process environment still changes, in two layers. (1) The native environ: libc `setenv` / `unsetenv` (`_putenv_s` on Windows) through JNA when it is on the class path, else the JDK 22+ foreign function API; native libraries see it. (2) Java's cached copy in `java.lang.ProcessEnvironment`, so `System.getenv`, `ext:getenv` / UIOP and `ProcessBuilder` children see it: reached with `setAccessible` when `--add-opens java.base/java.util=ALL-UNNAMED` (and `java.base/java.lang` on Windows) is given, else through `sun.misc.Unsafe`. On JDK 24+ the JDK prints a one-time warning for each; `--enable-native-access=ALL-UNNAMED` and the `--add-opens` flags silence them. `environment-unsupported-error` comes only when both layers fail, and `environment-unsupported-error-reason` says what each one said. A bad name (empty, or with `=`) signals `process-error`. Windows SBCL updates both the C runtime table and the Win32 block.

## Runtime discovery and explicit runtime (0.16.0)

`lisp-home` gives the directory of this Lisp's bundled systems (or NIL). `fresh-image-command` gives argv for a clean child of the running Lisp (or NIL; never for an embedded SBCL application). Neither launches a process.

A saved executable cannot discover its builder's runtime. Say it once at start:

```lisp
(process-protocol:use-lisp-runtime :runtime #p"/opt/sbcl/bin/sbcl"
                                   :core #p"/opt/sbcl/lib/sbcl/sbcl.core"
                                   :home "/opt/sbcl/lib/sbcl")   ; → T
(process-protocol:lisp-runtime)   ; → (:runtime #p"…" :core #p"…" :home #p"/opt/sbcl/lib/sbcl/")
(process-protocol:use-lisp-runtime) ; no keys: back to discovery
```

- Process-wide; each call replaces all three. A value is NIL, a physical pathname or a native namestring, absolute and not wild (else `process-error`, nothing changes). Existence is checked at use.
- An explicit part replaces the discovered one; a missing explicit part gives NIL, with no fallback. No explicit home on SBCL: looked up beside the effective core, then the effective runtime.
- Give `:runtime` together with `:core`. Meaning per Lisp: SBCL runtime and core; CCL kernel and heap image; ECL executable (core ignored); ABCL `java` and the ABCL jar.
- `sb-ext:*runtime-pathname*`, `*core-pathname*`, `SBCL_HOME` and `CLASSPATH` are left alone.

## Signals (0.4.2)

- `set-signal` records the handler only after the native install succeeds (Unix). A rejected install (e.g. an out-of-range number) leaves `get-signal` at its previous value (#12). Windows has no native install: the handler is recorded for in-process `raise-signal` as before.

## Signals on every Lisp (0.7.0)

- `signal-number`, `signal-name`, `valid-signals`: SBCL, ECL, CCL, ABCL and others. Numbers come from the image (CCL: its interface database; ABCL: the JVM), else a Linux / BSD table.
- `set-signal` / `raise-signal` on Unix: SBCL `enable-interrupt`; ECL `ext:set-signal-handler`; CCL kernel signal semaphores, the handler runs in a watcher thread; ABCL `sun.misc.Signal`.
- `signals-supported-p` → `T` when `set-signal` can install handlers here. Elsewhere `set-signal` signals `process-signal-error`.
- Lisps keep some signals for themselves (ECL: `:usr1`; CCL: `:usr1` and `:usr2`; the JVM: `:quit`). `set-signal` refuses them with `process-signal-error`.

## More signal names (0.9.0)

- Job control and the rest of POSIX: `:ttin` `:ttou` `:tstp` `:winch` `:urg` `:xcpu` `:xfsz` `:vtalrm` `:prof` `:sys` `:bus` `:io`; OS extras where they exist (`:emt` `:info` on Darwin/BSD, `:pwr` `:stkflt` on Linux). Each has a `:sig…` alias; `:poll` = `:io`, `:iot` = `:abrt`.
- Numbers come from the image first (SBCL `sb-unix`, ECL `ext:+SIG…+`, CCL interface database, the JVM); the Linux / BSD tables fill the rest. A name the OS lacks is not in `valid-signals`.

```lisp
(stack-process:set-signal :ttou :ignore)   ; children inherit SIG_IGN
```

## Exit hooks and Ctrl-C (0.8.0)

```lisp
(stack-process:add-exit-hook 'shutdown-io-groups)   ; runs at uiop:quit / normal exit
(handler-case (serve)
  (stack-process:user-interrupt () (stop-server)))  ; Ctrl-C (SIGINT) in the main thread
```

- `add-exit-hook` / `remove-exit-hook` / `exit-hooks` / `exit-hooks-supported-p`: one list, newest first, `eql` duplicates ignored, each hook runs once. Safe to call from several threads at once (0.15.0, a concurrency-protocol lock). A failing hook prints one line on `*error-output*`; the others still run and the exit code stays. Not run on an abort exit. SBCL `sb-ext:*exit-hooks*`, CCL `ccl:*lisp-cleanup-functions*`, ECL `si:*exit-hooks*`, ABCL a JVM shutdown hook.
- `user-interrupt` (type) / `user-interrupt-supported-p`: signalled inside a `continue` restart that resumes the interrupted code. SBCL `sb-sys:interactive-interrupt`, CCL `ccl:interrupt-signal-condition` (via `ccl:*break-hook*`), ECL `ext:interactive-interrupt`, ABCL a process-protocol condition. Unhandled: as before (ABCL exits 130).
- SBCL and ABCL: loading the system installs a SIGINT handler that hands Ctrl-C to the main thread; `set-signal :int` replaces it.

## Miser (0.11.0)

| Feature | Miser |
|---|---|
| `environment-variable`, `(setf environment-variable)`, `unset-environment-variable` | yes: `miser-sys:getenv`; libc `setenv` / `unsetenv` through `miser-ffi` (a module shipped with Miser, `require`d at load; no ASDF dependency) |
| Exit hooks | yes: `miser-sys:*exit-hooks*`; `exit-hooks-supported-p` is `T` |
| `user-interrupt` | `miser-sys:interactive-interrupt`: `handler-case` catches Ctrl-C. Miser offers `continue` only after the handlers ran, so a handler cannot resume: `user-interrupt-supported-p` is `NIL` |
| `raise-signal`, pid | yes: `kill(2)` through `miser-ffi`, `miser-sys:getpid` |
| `set-signal` | no: Miser has no signal handler API (FFI callbacks cannot run in a signal handler). `signals-supported-p` is `NIL`; `set-signal` signals `process-signal-error` |

## Inherited Mach exception ports (0.6.0)

macOS: a parent with an in-process crash reporter (Zed) hands its Mach exception port to the processes it starts. That port swallows SBCL's `brk` traps and the image spins ([lisp-mcp#27](https://github.com/egao1980/lisp-mcp/issues/27)). Call `reset-inherited-exception-ports` first thing in `main`; children inherit the cleared ports.

- `reset-inherited-exception-ports` → `T` when cleared. No-op (`NIL`) off SBCL on macOS.
- `inherited-exception-ports` → handlers still installed, `(mask port behavior)` each.
- `exception-ports &optional mask` → all entries for `mask` (default `+signal-mapped-exception-mask+`).

sb-alien only: no CFFI.

## License

MIT
