# Web common test cases: from the pentesting reference to the kit

Status: steps 1 and 2 of section 4 are built on requirements_kit_handover: \`rules/web-security.md\`, its pointers in views, controllers and policies, and the web sinks in \`kit security\` (tests in orchestrator_test.rb). Agents and skills in section 3 are not yet changed. Source: `PentestingEverything/Web Application Pentesting/README.md`, section "Common Test Cases" (12 groups, about 100 items). Companion: [API security coverage](api-security-coverage.md), which covers the API Top 10 and is already partly implemented on `requirements_kit_handover`.

## 1. Where each item is stopped

| Stage | Items it can stop | How |
|---|---|---|
| **Design** (story, contract, data model) | access control model, sensitive flows, upload types, password and reset rules, 2FA policy | the story and contract state the decision; `kit stories` and `kit contract` check that it is stated |
| **Development, RED** | most items: each is a spec that fails before the code exists | `rspec-agent` and the rules write the abuse case |
| **Development, GREEN and CLEAN** | injection, client-side, file and data-exposure items | the agent's rule and the sink it must not use |
| **Review** | everything in code, plus the sinks the scan finds | `kit security`, `kit check` (Brakeman, bundler-audit), `security-audit`, `code-review` |
| **Deployment** (not in the build loop) | CDN, DNS, TLS versions, cache headers, host header, subdomain takeover, credential-stuffing and brute-force traffic | a deployment checklist; active testing belongs to an authorized engagement, not to the build |

## 2. Items by group

Coverage column: **yes** means a rule or check in the kit already states it; **partly** means some of it is stated; **no** means nothing in the kit states it.

### Authentication and session (13 items)

| Item | Stage | Covered | Change needed | Where |
|---|---|---|---|---|
| Broken authentication, login bypass via SQL | RED, review | partly | a request spec with an injection string in the login form, asserting no login | `rspec-agent`, `authentication-flow` |
| Weak password policy, reuse, common passwords | design, RED | no | the policy stated in the story; a spec for each rule; a check against a common-password list | `authentication-flow`, `model-agent` |
| Credential stuffing, brute force | RED, deployment | partly (login rate limit) | a lockout after N failures; the rate limit for OTP and reset too | `authentication-flow` |
| Session fixation | RED | no | `reset_session` on login; a spec that the session id changes | `authentication-flow` |
| Session hijacking, cookie theft | RED, review | partly (httponly) | `secure` and `same_site` on the cookie, spec-checked | `authentication-flow` |
| Missing session timeout | design, RED | no | idle timeout stated; a spec that an idle session is refused | `authentication-flow` |
| Broken logout | RED | partly (`terminate_session`) | a spec that the token no longer works after logout; back-button is a browser cache rule (`Cache-Control: no-store`) | `authentication-flow`, `controller-agent` |
| Concurrent login | design | no | the policy stated (one session, or N); the rule that enforces it | `authentication-flow` |
| Cookie issues (HttpOnly, Secure, SameSite, scope) | review | partly | `kit security` checks `cookies` settings; spec | `kit/lib/security.rb`, `authentication-flow` |
| Session prediction | review | yes in part (`SecureRandom`) | `kit security` flags `rand`, `Random.new`, `Time.now` used for tokens | `kit/lib/security.rb`, `security-audit` |
| Two-factor bypass | design, RED | no | 2FA policy in the story; a spec that the second factor is required on every path, API included | `authentication-flow`, `controller-agent` |
| Password reset flaws (predictable token, no expiry, reuse, enumeration) | RED | no | token from `generate_token_for` or a digest; expiry; single use; the same response for an unknown address | `authentication-flow`, `model-agent` |

### Access control (12 items)

| Item | Stage | Covered | Change needed | Where |
|---|---|---|---|---|
| IDOR | RED | yes in part (policy and cross-user rule) | already in `api-security.md` for APIs; extend the same cross-user spec to web routes | `rules/policies.md` (done), `rspec-agent` |
| Missing authorization, frontend-only checks | review | partly | `kit security` lists controller actions with no `authorize` or `policy_scope` | `kit/lib/security.rb` |
| Improper access control, hidden endpoints | review | partly | a route audit: every route is under a policy | `security-audit` |
| Privilege escalation, role param | RED | yes in part (mass assignment rule) | the role field named in the cross-user and extra-field spec | `rules/controllers.md` (done for API) |
| Vertical and horizontal escalation | RED | partly | the spec matrix already in `policies.md` (every role) | `policy-agent` |
| Forced browsing | RED, review | no | a request spec for every admin path with a normal user | `rspec-agent` |
| Mass assignment | RED | yes (strong params, `api-security.md`) | extend the rule to web forms | `form-agent`, `rules/controllers.md` |
| Parameter tampering (price, quantity, discount) | design, RED | no | prices and discounts computed on the server; a spec that a client price is ignored | `service-agent`, `rspec-agent` |
| Business logic flaw (skipped steps, coupon reuse) | design, RED | no | the workflow states the allowed transitions; a spec per skipped step | `service-agent`, `rspec-agent` |
| Price manipulation (negative values, free purchase) | RED | no | validation of ranges in the model; a spec with a negative value | `model-agent` |
| Missing function-level access | RED | partly | same as vertical escalation | `policy-agent` |

### Injection (14 items)

| Item | Stage | Covered | Change needed | Where |
|---|---|---|---|---|
| SQL injection, blind SQL | review, RED | partly (`security-audit` example) | `kit security` flags string interpolation in `where`, `order`, `find_by_sql`, `pluck` | `kit/lib/security.rb`, `query-agent` |
| NoSQL, LDAP, XPath injection | — | not applicable to this stack | noted; applies only if such a store or directory is added | — |
| ORM injection | review | partly | the same sink scan; `order(params[...])` needs an allowlist | `kit/lib/security.rb`, `query-agent` |
| Command injection | review | no | `kit security` flags `system`, backticks, `%x`, `Open3` with a string from input | `kit/lib/security.rb`, `security-audit` |
| Code injection, eval | review | no | `kit security` flags `eval`, `instance_eval`, `class_eval` with input | `kit/lib/security.rb` |
| Template injection (SSTI) | review | no | `kit security` flags `render inline:` and `ERB.new` with input | `kit/lib/security.rb`, `views.md` |
| XXE | review | partly (`security-audit` example) | `kit security` flags `Nokogiri::XML` without `nonet` | `kit/lib/security.rb` |
| CRLF injection, response splitting | review | no | header values from input rejected; Rails escapes most, so a `headers[]` with input is flagged | `kit/lib/security.rb` |
| HTTP parameter pollution | RED | no | a spec with duplicate parameters | `rspec-agent` |
| Expression language injection | — | not applicable | noted | — |
| Template injection (generic) | review | as SSTI | — | — |

### Client-side (10 items)

| Item | Stage | Covered | Change needed | Where |
|---|---|---|---|---|
| XSS (reflected, stored) | RED, review | partly (`html_safe` example) | RED: a spec that stores a script tag and asserts it is escaped on render; `kit security` flags `html_safe`, `raw`, `<%==` | `rspec-agent`, `kit/lib/security.rb`, `views.md` |
| DOM XSS | GREEN | no | Stimulus and JS rule: no `innerHTML` from input; flagged by `kit security` for JS files | `stimulus-agent`, `kit/lib/security.rb` |
| Clickjacking | review, config | partly (Rails sets X-Frame-Options by default) | a spec that the header is present; CSP `frame-ancestors` | `security-audit` |
| Tabnabbing, reverse tabnabbing | GREEN | no | `target="_blank"` must carry `rel="noopener"`; flagged by `kit security` | `views.md`, `tailwind-agent`, `kit/lib/security.rb` |
| DOM clobbering, prototype pollution | GREEN | no | JS rule; deferred to the JS kit (`js_ai_agents`) | — |
| Client-side validation only | RED | no | every form validation has a server spec | `form-agent`, `rspec-agent` |
| Sensitive data in JS | review | no | `kit security` flags secrets in `app/javascript` and views | `kit/lib/security.rb` |

### File handling (10 items)

| Item | Stage | Covered | Change needed | Where |
|---|---|---|---|---|
| File upload, unrestricted upload, bypass | design, RED | partly (`active-storage-setup`) | the allowed types in the story; a spec that a disguised file is refused (content checked, not the extension); size limit | `active-storage-setup`, `rspec-agent` |
| LFI, path traversal, file download | RED, review | no | a spec with `../` in a file parameter; `kit security` flags `send_file`, `File.read`, `File.open` with input | `kit/lib/security.rb`, `controller-agent` |
| RFI | review | no | `kit security` flags `require`, `load` with input | `kit/lib/security.rb` |
| Directory listing, backup files, log file exposure | deployment, review | no | `public/` contains no backup files; logs filtered (`filter_parameters`) | `security-audit` |

### API and web services (10 items)

Mostly covered by the API work already done on this branch (`api-security.md`, the contract checks). Remaining:

| Item | Stage | Covered | Change needed | Where |
|---|---|---|---|---|
| Unsecured API, excessive data exposure, rate limiting, SSRF, improper input validation | design, RED | yes (`api-security.md`, contract checks) | none beyond the done work | — |
| CORS misconfiguration | config | no | `kit security` flags `origins "*"` and `credentials: true` together | `kit/lib/security.rb`, `security-audit` |
| GraphQL introspection | design | no | decision pending (P5 in the API coverage page) | — |
| WebSocket without authentication | RED | no | a spec that the channel refuses an unauthenticated connection | `rspec-agent`, `action-cable-patterns` |
| API versioning, old insecure APIs | design | yes in part (`api-versioning`; inventory check planned) | the old versions named in the contracts; deprecation rule | `api-versioning` |
| Insecure serialization | review | yes in part | `kit security` (YAML.load, Marshal) | `kit/lib/security.rb` |

### Security misconfiguration (12 items)

| Item | Stage | Covered | Change needed | Where |
|---|---|---|---|---|
| Missing security headers (CSP, HSTS, Permissions-Policy, X-Content-Type-Options) | config, review | partly (CSP in `security-audit`) | `kit security` reads `config/` for these headers and reports the ones missing | `kit/lib/security.rb`, `security-audit` |
| CSP too permissive | review | no | `kit security` flags `unsafe-inline` and `unsafe-eval` | `kit/lib/security.rb` |
| Debug mode, verbose errors, stack traces | config | partly | `kit security` reads `config.consider_all_requests_local` and `show_exceptions` in production | `kit/lib/security.rb` |
| Default credentials | design, review | no | `db/seeds.rb` and fixtures with a default password are flagged | `kit security` |
| Content-type confusion | config | no | `X-Content-Type-Options: nosniff` | config check |
| Directory listing | deployment | no | web server setting; deployment checklist | — |
| CDN misconfiguration, web cache deception | deployment | no | `Cache-Control` on pages with private data: `private`, `no-store` | `controller-agent`, deployment checklist |
| Third-party script risk | review | no | script sources in `importmap.rb` and layouts pinned and listed | `views.md`, `kit security` |
| Trace method enabled | deployment | no | web server setting | deployment checklist |

### Data exposure and storage (8 items)

| Item | Stage | Covered | Change needed | Where |
|---|---|---|---|---|
| Information disclosure | review | partly | `kit security` flags `render json:` of whole records | `kit/lib/security.rb`, `api-security.md` |
| Sensitive files (`.env`, configs) | review | no | `kit security` checks `.gitignore` for `.env` and `config/master.key` | `kit/lib/security.rb` |
| Hardcoded secrets | review | no | `kit security` flags key-shaped strings in code; a secret scanner is a decision | `kit/lib/security.rb` |
| Insecure storage (plaintext passwords) | RED | yes (`has_secure_password`) | a spec that the column holds a digest | `model-agent` |
| Weak hashing (MD5, SHA1) | review | no | `kit security` flags `Digest::MD5`, `Digest::SHA1` | `kit/lib/security.rb` |
| Mixed content | config | no | `force_ssl` covers it; a check that assets use https | `kit security` |
| Referrer leak | config | no | `Referrer-Policy` header | config check |
| Browser storage of tokens (localStorage) | GREEN | no | JS rule; `kit security` flags `localStorage` and `sessionStorage` with a token name | `kit/lib/security.rb`, `stimulus-agent` |

### Advanced and logic (8 items)

| Item | Stage | Covered | Change needed | Where |
|---|---|---|---|---|
| Race condition (double spend) | design, RED | no | a spec that runs two requests at once; a database lock or a unique constraint | `service-agent`, `migration-agent` |
| JWT issues | RED | partly (`api-versioning` pins algorithm) | the rules in `api-security.md` | done |
| OAuth misconfiguration | design | no | decision pending (P5) | — |
| SSO weak trust model | design | no | decision pending | — |
| CAPTCHA bypass | RED | no | decision pending; the flow is the sensitive-flow rule | — |
| Workflow bypass | design, RED | no | same as business logic | `service-agent`, `rspec-agent` |
| Replay attack | RED | no | idempotency key on the sensitive write; a spec that the replay is refused | `service-agent` |
| State management issues | RED | no | the state transitions named in the story | `service-agent` |

### Network and transport (6 items)

These are deployment and infrastructure items. The build loop cannot change them; it can check the application's settings:

| Item | Covered | Change needed |
|---|---|---|
| Missing HTTPS | partly (`force_ssl`) | `kit security` reads `production.rb` for `force_ssl` |
| Weak TLS, outdated TLS | no | deployment checklist; not in the build |
| Host header injection | no | `config.hosts` set in production; `kit security` reads it |
| Subdomain takeover | no | deployment checklist (DNS) |
| Web cache issues, poisoning | no | `Cache-Control` rule as above |

## 3. Agents and skills that will be modified

| Kind | File | Change | Items it covers |
|---|---|---|---|
| Skill | `authentication-flow/SKILL.md` | session fixation, cookie flags, idle timeout, lockout, 2FA policy, reset token rules, concurrent sessions | 13 auth items |
| Skill | `active-storage-setup/SKILL.md` | content-checked types, size limit, private storage, no inline serving of uploads | upload items |
| Skill | `security-audit/SKILL.md` | web common-test-case section by group; the deployment checklist | all groups |
| Skill | `code-review/SKILL.md` | point at the new sink scan for web items | review |
| Kit code | `kit/lib/security.rb` | new sinks and config reads: `send_file`, `render inline`, `system`, `eval`, `html_safe`, `target=_blank`, CORS, CSP, cookies, secrets, weak hashes, `localStorage`, production config | injection, client-side, file, misconfiguration, storage |
| Agent | `rspec-agent` | web abuse cases in RED (XSS storage, path traversal, forced browsing, HTTP parameter pollution, duplicate params, WebSocket auth) | most items |
| Agent | `policy-agent` | matrix for forced browsing and function-level access | access control |
| Agent | `service-agent` | server-side prices and limits, transition rules, idempotency, locks | logic items |
| Agent | `model-agent` | digest for reset tokens, range validation, digest-only password storage | storage, logic |
| Agent | `query-agent` | no interpolation in `where`, `order`, `find_by_sql`; allowlist for sort | injection |
| Agent | `form-agent` | server-side validation spec for each client-side rule; mass assignment on forms | client-side, access control |
| Agent | `stimulus-agent` | no `innerHTML` from input; no tokens in `localStorage` | DOM XSS, browser storage |
| Agent | `tailwind-agent` | `rel="noopener"` for `target="_blank"` (through the view rule) | tabnabbing |
| Agent | `migration-agent` | digest columns, no plaintext tokens or passwords; a unique constraint for race-prone rows | storage, race condition |
| Agent | `controller-agent`, `job-agent` | `Cache-Control` on pages with private data; logout and reset responses | session, cache |
| Rule | new `rules/web-security.md` | the web equivalent of `api-security.md`, one section per group, path-scoped to controllers, views, models, migrations and the JS | all groups |
| Rule | `rules/views.md`, `rules/controllers.md`, `rules/policies.md` | pointers to `web-security.md`; escaping and `target` rules | client-side |

`job-agent` and `controller-agent` are listed because they handle outbound calls and private responses. Nothing else in the agent set needs changing.

## 4. Order of work

1. `web-security.md` rule and its pointers (the stated decisions every agent loads).
2. `kit security` sinks and config reads: the largest single gain, deterministic, testable like the rest of the scan.
3. `authentication-flow`: the 13 session and reset items, since most are design decisions.
4. RED abuse cases in `rspec-agent` and the agents above.
5. `security-audit` by group, and a deployment checklist for the network items.

## 5. Decisions needed

| Decision | Options | Recommendation |
|---|---|---|
| Concurrent sessions | one, or N | state N in the story; default one |
| 2FA | required for all, or by role | required for admin and any money-moving action |
| Password policy | length and common-password list | 12 characters minimum, a common-password list; reuse history for 5 |
| Upload types | per story | named in the story; never a blacklist |
| Deployment checklist owner | the team | the team runs it; the kit writes the checklist |
| GraphQL, OAuth, SSO, CAPTCHA | — | decide when a story needs them |

## 6. Not verified

- The 2FA, password reset and lockout behaviour of the Rails 8 authentication generator. The sessions controller in the skill uses `rate_limit`; the rest must be checked against the generator's current output before `authentication-flow` is changed.
- Rails defaults for `X-Frame-Options` and the other headers. Stated here from memory of Rails' defaults; check `config/initializers` in a generated app.
