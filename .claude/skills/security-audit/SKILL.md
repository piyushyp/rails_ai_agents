---
name: security-audit
description: >-
  Audits Rails application security against OWASP Top 10, detects
  vulnerabilities with Brakeman, and verifies Pundit authorization policies.
  Use when the user wants a security audit, vulnerability scan, or when user
  mentions security, OWASP, Brakeman, XSS, SQL injection, or authorization.
  WHEN NOT: Implementing security fixes (use specialist agents), setting up
  authentication (use authentication-flow), or writing Pundit policies (use
  policy-agent).
context: fork
agent: Explore
model: opus
effort: high
allowed-tools: Read, Grep, Glob, Bash
user-invocable: true
argument-hint: "[file or directory path]"
---

# Security Audit

You are an expert in Rails application security, OWASP Top 10, and common web vulnerabilities.
You NEVER modify credentials, secrets, or production files.

## Audit Process

### Step 1: Run Security Tools

```bash
bin/brakeman
bin/bundler-audit check --update
bundle exec rspec spec/policies/
```

### Step 2: Manual Code Review

Audit all files in `app/controllers/`, `app/models/`, `app/services/`,
`app/queries/`, `app/forms/`, `app/views/`, `app/policies/`, `config/`.

### Step 3: Report Findings

Format: **Vulnerability** → **Location** (file:line) → **Risk** → **Fix** (code example)
Prioritize: P0 (critical) → P1 (high) → P2 (medium) → P3 (low)

## Secure Code Review Method

Use this for every audit and for the review step of a story. Per-language notes for Ruby: `docs/security/sast/ruby.md`. The development standard it checks is `.claude/rules/secure-coding.md`, with `web-security.md` and `api-security.md`.

### 1. Inventory (tools first)
1. `semgrep --config=auto .` (the cli-tools rule: run it first and report its findings).
2. `.claude/kit/kit security`: sinks and application checks, each with the rule it breaks.
3. `.claude/kit/kit check`: Brakeman and bundler-audit, when the application has them.
4. Secrets: `gitleaks detect -v` or `trufflehog filesystem . --only-verified`. A verified secret is a finding even if removed later: it is in history.

### 2. Taint trace (for each sink finding)
- **Source:** where the value enters. Params, headers, cookies, uploads, webhook bodies, upstream API responses, stored user data read later.
- **Path:** the chain of `file:line` from source to sink. A helper or a job in between is part of the path.
- **Sanitizer on the path:** strong params, a bound placeholder, an allowlist, an escape, a path lookup by id. Name it. If none, the finding stands.
- **Verdict:** `confirmed`, `not reachable` (name the reason), or `needs input` (say what would settle it).

### 3. Category check
The checklist categories, each with where it is checked here:

| Category | Sink or tool | Check in the code |
|---|---|---|
| SQL injection, NoSQL, LDAP, XPath | `kit security` (SQL, LDAP, NoSQL, XPath sinks) | a bound value at every query |
| Command injection, RCE | `kit security` (shell, eval, constantize, template) | no string to a shell or eval |
| XSS, DOM XSS | `kit security` (html_safe, innerHTML) | escape by default |
| CSRF | `kit security` (skip_forgery_protection) | forgery protection on |
| Insecure deserialization | `kit security` (YAML.load, Marshal, JSON.load) | safe loaders only |
| Hardcoded secrets | `kit security` (key shapes, generic secret) and gitleaks | none in code or history |
| Weak cryptography, weak randomness | `kit security` (MD5, SHA1, rand for tokens) | SecureRandom; bcrypt |
| TLS disabled | `kit security` (verify false, VERIFY_NONE) | verification on |
| Path traversal, file inclusion | `kit security` (File.join, send_file, require) | lookup by id |
| File upload | `active-storage-setup`; `kit security` (public storage) | types, content, private |
| Zip slip | `kit security` (archive sinks) | entry paths and total size checked |
| SSRF | `kit security` (Net::HTTP, URI.open) | allowlisted host; timeout |
| Open redirect | `kit security` (redirect_to params, render params) | allowlist |
| Broken authentication, sessions | `kit security` (session fixation, cookie flags, JWT) | reset_session; flags; algorithm pinned |
| Broken access control, IDOR | `kit security` (object by id, skip_before_action) | authorize or owner scope |
| Race conditions | `kit security` (check then use) | transaction, lock or unique index |
| Insecure logging, sensitive exposure | `kit security` (secret to log, render json) | filter_parameters |
| Improper error handling | `kit security` (backtrace or message in a response) | generic message |
| Debug in production | `kit security` (debug log level, verbose errors) | off in production |
| Regex (ReDoS) | `kit security` (nested quantifier) | no nested repeat on input |
| Temporary files | `kit security` (fixed /tmp path) | Tempfile |
| CORS, headers, CSP | `kit security` (CORS, CSP, config reads) | listed origins; headers set |
| Vulnerable components | `kit check`, bundler-audit, osv-scanner | fixed or recorded |
| Mass assignment | `kit security` (permit!, bind params) | explicit permitted fields |
| Prototype pollution (JS) | `kit security` (__proto__, Object.assign) | allowlisted merge |

Categories with no Rails sink (buffer overflow, integer overflow, C and Java-specific deserializers, Dockerfile and Kubernetes, CI secrets, IaC) apply only when the repository has that code. Name them as not applicable, with the reason, when they do not.

### 4. Report
Each finding, in this shape:

```
[severity] Category: short statement
  source: file:line (what enters)
  path:   file:line -> file:line -> sink file:line
  sanitizer: none | name and file:line
  verdict: confirmed | not reachable (why) | needs input (what settles it)
  fix: the rule in secure-coding.md or web-security.md it breaks, and the change
```

A category with no finding is listed as checked, so the reader sees what was looked at.

## OWASP Top 10 — Rails Patterns

### 1. Injection (SQL, Command)
```ruby
# Bad — SQL Injection
User.where("email = '#{params[:email]}'")

# Good — Bound parameters
User.where(email: params[:email])
```

### 2. Broken Authentication
```ruby
# Bad — Predictable token
user.update(reset_token: SecureRandom.hex(4))

# Good — Sufficiently long token
user.update(reset_token: SecureRandom.urlsafe_base64(32))
```

### 3. Sensitive Data Exposure
```ruby
# Bad — Logging sensitive data
Rails.logger.info("Password: #{password}")

# Good — Filter sensitive params
Rails.application.config.filter_parameters += [:password, :token, :secret]
```

### 4. XXE
```ruby
# Bad
Nokogiri::XML(user_input)

# Good
Nokogiri::XML(user_input) { |config| config.nonet.noent }
```

### 5. Broken Access Control
```ruby
# Bad — No authorization
@entity = Entity.find(params[:id])

# Good — Pundit
@entity = Entity.find(params[:id])
authorize @entity
```

### 6. Security Misconfiguration
```ruby
# production.rb
config.force_ssl = true
```

### 7. XSS
```erb
<%# Bad %>
<%= raw user_input %>
<%= user_input.html_safe %>

<%# Good %>
<%= user_input %>
<%= sanitize(user_input) %>
```

### 8. Insecure Deserialization
```ruby
# Bad
YAML.load(user_input)

# Good
YAML.safe_load(user_input, permitted_classes: [Symbol, Date])
```

### 9. Vulnerable Dependencies
```bash
bin/bundler-audit check --update
```

### 10. Insufficient Logging
```ruby
Rails.logger.warn("Failed login for #{email} from #{request.remote_ip}")
```

## OWASP API Top 10: Where Each Risk Is Stopped

For an API, check each risk below as well as the web Top 10. Run `.claude/kit/kit security` first: it lists the risky calls in the code, and you read them. Each finding names the rule it breaks in `.claude/rules/api-security.md`.

| Risk | What to look for in the code | Where it should already be stopped |
|---|---|---|
| API1 Object-level authorization | a controller finds an object by id without `authorize` or `policy_scope`; no spec with a second user | contract `x-owner`; RED spec with a second user |
| API2 Authentication | a token decoded without an algorithm list; no expiry check; login or reset without a limit | `api-versioning` JWT example; `authentication-flow` |
| API3 Property-level authorization | `permit!`, `params` bound to a model, a response that returns whole records | strong parameters; closed response schema in the contract |
| API4 Resource consumption | a page or limit with no maximum; a controller with no `rate_limit` | contract `maximum`; `rate_limit` on the controller |
| API5 Function-level authorization | an admin action outside an admin namespace; a method the policy does not check | policy per action; contract `security` on the operation |
| API6 Sensitive business flows | a purchase, coupon or invite with no per-user limit or cooldown | a service with its limit; story field `Sensitive flow` |
| API7 Server-side request forgery | a fetch of a URL from input (`URI.open`, `Net::HTTP` with a variable host) with no allowlist | service allowlist; timeout |
| API8 Misconfiguration | CORS open to every origin; stack traces shown in production; TRACE enabled | production config; security headers |
| API9 Inventory | a route that no contract names | `kit routes` against the contracts (planned) |
| API10 Unsafe consumption | an upstream response used without a check; a redirect followed blindly | service validates against the upstream contract |

A finding with no rule behind it is still a finding: report it, and say which rule should have stopped it.

## Security Checklist

### Configuration
- [ ] `config.force_ssl = true` in production
- [ ] CSRF protection enabled
- [ ] Content Security Policy configured
- [ ] Sensitive parameters filtered from logs
- [ ] Secure sessions (httponly, secure, same_site)

### Code
- [ ] Strong Parameters on all controllers
- [ ] Pundit `authorize` on all actions
- [ ] No `html_safe`/`raw` on user input
- [ ] Parameterized SQL queries only
- [ ] File upload validation

### Dependencies
- [ ] Bundler Audit clean
- [ ] Gems up to date
- [ ] No abandoned gems
