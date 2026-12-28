---
paths:
  - "app/**/*.rb"
  - "app/**/*.erb"
  - "app/javascript/**/*.js"
  - "lib/**/*.rb"
  - "config/**/*.rb"
  - "db/migrate/**/*.rb"
  - "spec/**/*.rb"
---

# Secure Coding Conventions

The standard the code is written to, and the list the review checks it against (`security-audit`, "Secure Code Review Method"). Each section names the checklist items it answers, by name. The web and API rules are in `web-security.md` and `api-security.md`; this file covers the rest of the code.

## Taint: validate at the boundary, use at the sink
- Every value from outside is tainted: params, headers, cookies, uploads, webhook bodies, upstream API responses, and stored user data read back later.
- Validate the shape where the value enters (strong params, a form object, a contract check). Use it at the sink with the sink's own safe form.
- Allowlist, never blocklist: names, sort columns, file types, hosts and templates come from a list the code owns.

## Injection [SQL injection, command injection, RCE, NoSQL, LDAP, XPath]
- Bind every value: `where(id: x)`, `?` or named placeholders. No string built with `+`, `#{}` or `format`.
- No `system`, backticks, `%x` or `IO.popen` with a string. Pass an array, and an allowlisted command.
- No `eval`, `instance_eval`, `class_eval`, `send` or `constantize` with input.

## Deserialization [insecure deserialization]
- `YAML.safe_load`, `JSON.parse` (never `JSON.load`), no `Marshal.load` on data from outside.
- Jobs and caches take ids and plain values, never objects.

## Output and templates [XSS, RCE]
- Escape by default. `html_safe`, `raw`, `<%==`, `innerHTML`, `insertAdjacentHTML` and `document.write` only on a value the code built.
- Templates are fixed files. No `render inline:` or `ERB.new` with input.

## Files, paths and archives [file inclusion, path traversal, file upload, zip slip]
- A path from input is never joined to a directory. Look the file up by id.
- Archives: each entry's resolved path stays inside the target directory, and total size and entry count are limited before extracting.
- Temporary files: `Tempfile` or `Dir.mktmpdir`; never a fixed or guessable path under `/tmp`.

## Redirects and outbound calls [SSRF, open redirect]
- Redirect targets from input go through an allowlist or a token-to-URL map.
- Outbound calls set a timeout, use an allowlisted host, and refuse private addresses (see `api-security.md`, API7).

## Cryptography and randomness [insecure cryptography, weak randomness]
- Tokens, codes and nonces come from `SecureRandom` or a digest-backed generator, never `rand`, `Random.new` or `Time.now`.
- Passwords: `has_secure_password` (bcrypt). Other data: SHA-256 or better. No MD5, SHA1, DES, 3DES, RC4, ECB.
- TLS certificate checks stay on: no `verify: false`, no `VERIFY_NONE`.

## Secrets [hardcoded credentials and secrets]
- No secret, key or token literal in code, fixtures, specs or config. Use Rails credentials or the environment.
- A secret that reached a commit is rotated; a scanner finding is treated as leaked.

## Logging and errors [sensitive data exposure, insecure logging]
- Logs never carry passwords, tokens, authorization headers or card data. `config.filter_parameters` lists them.
- A user sees a generic message. Details go to the log. No `e.message`, backtrace or SQL in a response.
- Debug logging (`log_level = :debug`) is not on in production.

## Authentication and authorization [broken authentication, broken access control, IDOR]
- Every action states its check. `skip_before_action :authenticate` is justified in a comment.
- An object loaded by id from the request is checked against the caller (`authorize`, `policy_scope`, or an owner scope). See `policies.md`.
- Missing role checks are a finding, not a style note.

## Race conditions [race conditions]
- A check and the write it guards run in one transaction, with a lock or a unique index. A check followed by a separate write is a finding.

## Regular expressions [ReDoS]
- No nested quantifiers over input, such as `(a+)+` or `(.*)+`. Limit input length before a regex runs on it.

## Dependencies [vulnerable components]
- `bundler-audit` and the JavaScript pins run in review. A known vulnerable gem is fixed or recorded with a reason.

## What checks these
- `kit security`: the sinks above, with the rule each one breaks.
- `kit check`: Brakeman and bundler-audit, when the application has them.
- `security-audit`: the taint trace from source to sink, category by category.
