---
paths:
  - "app/controllers/**/*.rb"
  - "app/views/**/*.erb"
  - "app/components/**/*.rb"
  - "app/components/**/*.erb"
  - "app/models/**/*.rb"
  - "app/policies/**/*.rb"
  - "app/services/**/*.rb"
  - "app/queries/**/*.rb"
  - "app/javascript/**/*.js"
  - "db/migrate/**/*.rb"
  - "spec/requests/**/*.rb"
  - "spec/system/**/*.rb"
  - "spec/policies/**/*.rb"
---

# Web Security Conventions

Each section answers one group of the Common Test Cases (web pentesting reference). The API items are in `api-security.md`. `kit security` finds the sinks named here in the code; `security-audit` reviews the rest. Coverage and reasons: docs/security/web-common-test-cases.md.

## Authentication and Sessions [Authentication, Session, Two-Factor, Password Reset]
- The session id changes on login: call `reset_session` before storing the user. RED: the id before and after login differs.
- Session cookies set `httponly`, `secure` and `same_site`. Check each flag in a spec; do not assume a default.
- An idle timeout and an absolute timeout are stated in the story. RED: an idle session is refused.
- Logout deletes the server-side session, not only the cookie. RED: the old token fails after logout.
- Login, OTP and reset have a limit; repeated failures lock the account for the period the story states. RED: the attempt past the limit is refused.
- Password reset: the token comes from `generate_token_for` or is stored as a digest; it expires; it works once; an unknown address gets the same response as a known one.
- Two-factor is required on every path the story names (web, API, reset). RED: a login without the second factor does not reach a protected page.
- Passwords use `has_secure_password`. The minimum length and common-password check are stated in the story.

## Access Control [IDOR, Authorization, Escalation, Forced Browsing, Business Logic]
- Every action is checked with `authorize` or `policy_scope`. A check in the view alone does not count.
- Each admin path has a request spec with a normal user: the path is refused.
- The server decides prices, discounts, totals and roles. A client-sent value is ignored. RED: a negative or client price is rejected.
- Business steps follow the transitions the story names. RED: a skipped step is refused.
- A coupon, invite or other one-use action is enforced by a unique index, not only a check in code.
- Web forms follow the strong-parameters rule in `api-security.md` (API3): list fields; never `permit!`.

## Injection [SQL, NoSQL, Command, Code, Template, XXE, CRLF, Parameter Pollution]
- No string interpolation in `where`, `order`, `pluck`, `joins`, `group` or `find_by_sql`. Use placeholders. Sort columns come from an allowlist.
- No `system`, backticks, `%x`, `Open3` or `IO.popen` with input. Pass arguments as an array; never a shell string.
- No `eval`, `instance_eval`, `class_eval` or `constantize` on input without an allowlist.
- No `render inline:` or `ERB.new` with input. Render fixed templates.
- XML is parsed with `NONET` (entity expansion off) when it comes from outside.
- A header value from input is refused if it contains a line break.
- RED: a request with duplicate parameters gets the value the contract names, not the last one sent.

## Client-Side [XSS, DOM XSS, Tabnabbing, Clickjacking, Client-Side Validation]
- Escape by default. `html_safe`, `raw` and `<%==` only on a value the code built. RED: a stored script tag renders escaped.
- A `target="_blank"` link carries `rel="noopener"` on the same tag.
- Stimulus and JS write text, not HTML: no `innerHTML`, `insertAdjacentHTML` or `document.write` with input. Use `textContent`.
- Every client-side validation has a server-side spec. The client check is for convenience only.
- No secret, key or token in views, JavaScript or `importmap.rb`.
- Frame protection is checked by a spec that reads the response header (`X-Frame-Options` or CSP `frame-ancestors`); the default is not assumed.

## Files [Upload, Path Traversal, LFI, RFI, Directory Listing, Backup Files]
- Uploads: the allowed types are named in the story. The content is checked, not the extension. A size limit is set. Private files are served through a controller with `authorize`, never from a public URL.
- A path or file name from input never reaches `File.read`, `send_file` or `require`. Look the file up by id.
- RED: a `../` path in any file parameter is refused.
- Backup and log files stay out of `public/`. Logs use `filter_parameters`.

## Web Services [CORS, WebSocket, GraphQL]
- CORS lists its origins. A wildcard origin is not used with credentials.
- A WebSocket channel refuses an unauthenticated connection. RED: a connection without a session is rejected.
- GraphQL introspection and depth limits are a decision in the story (see api-security-coverage.md, P5).

## Security Misconfiguration [Headers, CSP, Debug, Errors, Default Credentials, Cache]
- Production sends HSTS (`force_ssl`), `X-Content-Type-Options: nosniff`, a `Referrer-Policy` and a `Permissions-Policy`.
- The CSP has no `unsafe-inline` and no `unsafe-eval`.
- Production: `consider_all_requests_local` is false, no stack trace reaches the user, and `config.hosts` is set.
- No default credential in seeds, fixtures or configuration.
- A page with private data sends `Cache-Control: private, no-store`.
- Third-party scripts are pinned and listed in `importmap.rb` or the layout. No script loads from an unlisted host.

## Data Exposure and Storage [Hashing, Secrets, Browser Storage, Mixed Content, Referrer]
- Passwords and tokens are stored as digests. No migration adds a plaintext secret column.
- MD5 and SHA1 are not used for passwords or tokens. Use `has_secure_password` for passwords; SHA-256 for other data.
- Secrets live in Rails credentials or the environment. `.env` and `config/master.key` are in `.gitignore`.
- No token in a URL query string. `Referrer-Policy` is set.
- Every asset and link is https.
- Tokens are not kept in `localStorage` or `sessionStorage`. The session lives in the httponly cookie.

## Advanced and Logic [Race Condition, Replay, State, CAPTCHA, OAuth, SSO]
- A race-prone update (balance, stock, seats) takes a row lock or relies on a unique constraint. Where the story says it matters, a spec runs two requests at once.
- A sensitive write takes an idempotency key. A repeat with the same key is refused.
- JWT rules are in `api-security.md` (Tokens).
- CAPTCHA, OAuth and SSO are decided in the story before they are built (see api-security-coverage.md, P5).

## Network and Transport [TLS, Host Header, Cache, DNS, CDN]
- Deployment, not the build loop. The kit reads `force_ssl` and `config.hosts`. TLS versions, DNS, subdomain takeover and CDN caching are in the deployment checklist.

## What checks these
- `kit security`: the risky sinks in the code, with the rule each one breaks. It reports; it decides nothing.
- `kit check`: Brakeman and bundler-audit, when the application has them.
- `rspec-agent`: the RED cases above, written before the code.
- `security-audit`: the review, by group.
