# Text pipes: default encoding from the locale (#48)

Follow-up of locale-protocol#2 (user decision cl-stack#1083: text encoding and line end are locale parameters). Python `subprocess` text mode uses the locale encoding; process-protocol's default has been a fixed `:utf-8`.

```lisp
(process-protocol:default-external-format)          ; → :utf-8 (LANG=de_DE.UTF-8, or no codeset)
(locale-protocol:with-locale-parameters (:encoding :euc-jp)
  (process-protocol:default-external-format))       ; → :euc-jp
(process-protocol:default-external-format ja-locale) ; explicit locale
```

## Locked decisions

- New export `(default-external-format &optional (locale (locale-protocol:current-locale)))` → `(locale-protocol:locale-parameter :encoding locale)`: the IANA / Java keyword as locale-protocol gives it (`:utf-8`, `:euc-jp`, `:shift_jis`, `:windows-1251`), unchanged. Read at each call; nothing is cached.
- `backend-run` / `backend-launch` docstrings and README: when the caller leaves `:external-format` out, a backend uses `(default-external-format)` read at the call (was: `:utf-8`). An explicit `:external-format` wins as before. `:octets` capture and octet pipes are unaffected.
- Turning the IANA keyword into the Lisp's own external-format designator is the backend's job, through encoding-protocol (no mapping table in process-protocol; no private mini-implementation).
- **Line end: no translation.** Pipes pass line ends through as the child writes them (UIOP, Java `ProcessBuilder`); `:line-end` is not read. Python's universal-newline mode is a reader feature, not a pipe default.
- The child's environment is separate: `LANG` / `LC_ALL` are neither read nor changed by this.
- New dependency: `process-protocol` → `(:version "locale-protocol" "0.2.0")` (locale-protocol needs only uiop).
- No new condition or restart. A locale whose `:encoding` the backend cannot use is the backend's `process-error`.

Tests: `tests/encoding-default-test.lisp`.
