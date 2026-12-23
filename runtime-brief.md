# Runtime discovery

The cl-repository client needs to locate bundled systems and start a clean child of the Lisp running the client. Both operations belong to the process-protocol package. They need no backend or new dependency.

## Locked decisions

- `(lisp-home)` returns an absolute directory pathname for the current implementation's bundled systems, or `nil` when unknown. For SBCL use the actual home for the running runtime. Preserve the user's environment, including any explicit override of `SBCL_HOME`.
- `(fresh-image-command)` returns a fresh list of strings beginning with the absolute executable path. Append the implementation's evaluation or load arguments directly. Suppress user initialization and interactive prompts. Return `nil` when a safe child cannot be identified. In particular, an embedded SBCL core must never relaunch the application.
- Keep the SBCL core and dynamic space size, the CCL kernel and image, the absolute ECL executable and the ABCL jar and classpath. An absent or relative ECL executable yields `nil`. Do not launch a process during discovery.
- Both functions accept no arguments. Unsupported cases return `nil` without a new condition or restart. Existing process conditions keep their semantics.
