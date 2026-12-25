# Runtime discovery

The cl-repository client needs to locate bundled systems and start a clean child of the Lisp running the client. Both operations belong to the process-protocol package. They need no backend or new dependency.

## Locked decisions

- `(lisp-home)` returns an absolute directory pathname for the current implementation's bundled systems, or `nil` when unknown. For SBCL use the actual home for the running runtime. Preserve the user's environment, including any explicit override of `SBCL_HOME`.
- `(fresh-image-command)` returns a fresh list of strings beginning with the absolute executable path. Append the implementation's evaluation or load arguments directly. Suppress user initialization and interactive prompts. Return `nil` when a safe child cannot be identified. In particular, an embedded SBCL core must never relaunch the application.
- Keep the SBCL core and dynamic space size, the CCL kernel and image, the absolute ECL executable and the ABCL jar and classpath. An absent or relative ECL executable yields `nil`. Do not launch a process during discovery.
- Both functions accept no arguments. Unsupported cases return `nil` without a new condition or restart. Existing process conditions keep their semantics.

## Explicit runtime (#50)

A saved SBCL executable has `sb-ext:*runtime-pathname*` = `*core-pathname*` = the image file, so discovery finds no child command and no home. The program that saved it (cl-repository#535) knows the builder's runtime, core and home and says so once at start.

```lisp
(process-protocol:use-lisp-runtime :runtime #p"/opt/sbcl/bin/sbcl"
                                   :core #p"/opt/sbcl/lib/sbcl/sbcl.core"
                                   :home #p"/opt/sbcl/lib/sbcl/")   ; → T
(process-protocol:lisp-runtime)
;; → (:runtime #p"/opt/sbcl/bin/sbcl" :core #p"…/sbcl.core" :home #p"/opt/sbcl/lib/sbcl/")
(process-protocol:fresh-image-command)  ; → ("/opt/sbcl/bin/sbcl" "--core" "…/sbcl.core" …)
(process-protocol:lisp-home)            ; → #p"/opt/sbcl/lib/sbcl/"
(process-protocol:use-lisp-runtime)     ; no keys: back to discovery
```

### Locked decisions

- Supersedes "Both functions accept no arguments" only in this way: `lisp-home` and `fresh-image-command` still take no arguments; they read the explicit values set by `use-lisp-runtime`.
- `(use-lisp-runtime &key runtime core home)` → `T`. Process-wide (a global value, not a dynamic binding); each call replaces all three values, so no keys clears them. Exported, with `lisp-runtime`.
- Each value is NIL (discover that part as before) or a pathname designator: a pathname or a native namestring (`uiop:parse-native-namestring`). It must be absolute and not wild. Anything else signals `process-error` and changes nothing. Existence is not checked here (the file may come later); it is checked when used.
- `home` is stored as a directory pathname (`uiop:ensure-directory-pathname`), so `"/opt/sbcl/lib/sbcl"` works.
- `(lisp-runtime)` → a fresh plist `(:runtime r :core c :home h)`, always these three keys in this order, NIL for a part not given.
- `fresh-image-command`: an explicit part replaces the discovered one; the other parts are discovered. An explicit part that does not exist gives NIL, never a fallback to discovery. Same flags as discovery. Per Lisp: SBCL runtime and core (equal ones still give NIL: an embedded application); CCL kernel and heap image; ECL runtime = the executable, core ignored; ABCL runtime = the `java` executable, core = the ABCL jar.
- `lisp-home`: an explicit `home` → that directory (its truename) when it exists, else NIL (no fallback). No explicit home on SBCL: looked up beside the effective core, then the effective runtime, as now. Other Lisps: as now.
- Nothing else changes: `sb-ext:*runtime-pathname*`, `*core-pathname*`, `SBCL_HOME`, `CLASSPATH` and the module providers are left alone. Installing a contrib module provider stays with the caller (out of scope).
- No new condition, restart or dependency.

Tests: `tests/runtime-explicit-test.lisp`.
