# Ruby (Rails) Secure Code Review Notes

> Practical Ruby and Rails secure code review notes for pentesters, AppSec engineers and the rails_ai_agents build loop. Same structure as the Python, Java and Kotlin notes in the pentesting reference folder. Applied by `.claude/kit/lib/security.rb` and `.claude/rules/secure-coding.md`.

---

## 1. User Input Sources (Taint Sources)

| Source | Example | Risk |
|---|---|---|
| Parameters | `params[:id]`, `params.permit` input | injection, IDOR, mass assignment |
| Headers | `request.headers["X-Role"]` | header trust, host header |
| Cookies | `cookies[:session]`, `cookies.signed` | session tampering if unsigned |
| Raw body | `request.raw_post`, `request.body.read` | deserialization, JSON injection |
| Uploads | `params[:file]`, `ActionDispatch::Http::UploadedFile` | malicious files, path traversal |
| Client address | `request.remote_ip`, `X-Forwarded-For` | spoofed unless trusted proxies are set |
| Environment | `ENV["..."]` | secret leakage in logs or responses |
| Stored data read later | a user's name shown in an admin page | second-order SQL injection, stored XSS |
| Webhooks and upstream APIs | a JSON body from a third party | SSRF follow-ups, unvalidated shape |
| Cache keys from input | `Rails.cache.fetch(params[:key])` | cross-user cache reads |

### Example

```ruby
user = params[:user]
```

`params[:user]` is attacker-controlled. Trace it from here.

---

## 2. Taint Flow Concept

```text
params[:host]
   ↓  string interpolation
system("ping #{host}")
   ↓
command injection
```

---

## 3. Dangerous Sinks

| Vulnerability | Sink |
|---|---|
| SQL injection | `where("... #{x}")`, `order(params[:s])`, `find_by_sql`, `connection.execute`, `pluck` with a string |
| Command injection | `system`, backticks, `%x()`, `IO.popen`, `Open3.*`, `Kernel#open` with `|` |
| Code injection | `eval`, `instance_eval`, `class_eval`, `send(params)`, `public_send`, `constantize`, `const_get` |
| Template injection | `render inline:`, `ERB.new(input)`, `render template: params[...]` |
| XSS | `html_safe`, `raw`, `<%==`, `content_disposition: inline` for user uploads |
| Open redirect | `redirect_to params[...]`, `redirect_back` (referrer is attacker-controlled) |
| Path traversal | `File.read`, `File.open`, `send_file`, `File.join` with input |
| SSRF | `Net::HTTP`, `URI.open`, `open-uri`, Faraday, HTTParty with input URLs |
| Deserialization | `YAML.load`, `Marshal.load`, `JSON.load` |
| XXE | `Nokogiri::XML` without `NONET` |
| Weak crypto | `Digest::MD5`, `Digest::SHA1`, `rand`, `Random.new` for tokens |
| Mass assignment | `update(params)`, `new(params)`, `permit!` |
| Search | `ransack(params[:q])` without whitelisted attributes |
| Archives | `Zip::File`, `unzip`, `untar` |
| Temp files | fixed paths under `/tmp` |

---

## 4. SQL Injection

### Vulnerable
```ruby
User.where("email = '#{params[:email]}'")
User.order(params[:sort])
```

### Attack
```text
' OR '1'='1
(SELECT ... ) in the sort parameter
```

### Secure
```ruby
User.where(email: params[:email])
User.where("email = ?", params[:email])
SORTABLE = %w[name created_at].freeze
User.order(SORTABLE.include?(params[:sort]) ? params[:sort] : "name")
```

### Things to check
- Interpolation (`#{}`) or `+` inside `where`, `order`, `joins`, `group`, `having`, `pluck`, `find_by_sql`, `execute`
- Second order: a value stored safely and read back into a query later
- `ransack` with unrestricted attributes

---

## 5. Command Injection

### Vulnerable
```ruby
system("ping #{params[:ip]}")
`ping #{params[:ip]}`
```

### Attack
```text
127.0.0.1; id
```

### Secure
```ruby
system("ping", "-c", "1", ip)
IO.popen(["ping", "-c", "1", ip]) { |io| io.read }
```

### Things to check
- A single string to `system`, backticks or `%x` (the shell parses it)
- `Kernel#open` with a leading `|` runs a command
- Arguments built with interpolation

---

## 6. Path Traversal

### Vulnerable
```ruby
send_file Rails.root.join("files", params[:name])
```

### Attack
```text
../../config/database.yml
```

### Secure
```ruby
doc = current_user.documents.find(params[:id])
send_file doc.path
```

### Things to check
- `File.join` and `Pathname#join` with input: an absolute input replaces the base
- Upload file names kept as user input
- Logs and backups readable through a static route

---

## 7. SSRF

### Vulnerable
```ruby
Net::HTTP.get(URI(params[:url]))
```

### Attack
```text
http://169.254.169.254/latest/meta-data/
http://localhost:6379/
```

### Secure
Allowlisted host, a timeout, no redirects to other hosts, and private addresses refused. See `api-security.md` (API7).

---

## 8. Cross-Site Scripting

### Vulnerable
```erb
<%= raw(params[:note]) %>
<%= params[:note].html_safe %>
```

### Secure
```erb
<%= params[:note] %>
```

### Things to check
- `html_safe` and `raw` on anything the code did not build
- `sanitize` with a permissive `attributes` or `tags` list
- User uploads served inline (`disposition: :inline`), including SVG and HTML files
- Markdown rendered without sanitizing

---

## 9. Template Injection (SSTI)

### Vulnerable
```ruby
render inline: params[:template]
ERB.new(params[:body]).result(binding)
```

### Risk
Code execution in the server process.

### Secure
Fixed template files chosen by a key from an allowlist.

---

## 10. Insecure Deserialization

### Vulnerable
```ruby
YAML.load(request.raw_post)
Marshal.load(Base64.decode64(params[:data]))
```

### Secure
```ruby
YAML.safe_load(data, permitted_classes: [], aliases: false)
JSON.parse(data)
```

### Things to check
- `Marshal` on cookies, cache values or job arguments
- `JSON.load` (it can build objects)
- Jobs that take serialized objects rather than ids

---

## 11. Authentication and Authorization

### Dangerous pattern
```ruby
if params[:admin] == "true"
```

### Check
- A role or owner taken from the request
- `skip_before_action :authenticate` without a reason
- An object loaded with `Model.find(params[:id])` and no owner check
- Session not reset on login (`reset_session`)
- JWT verified without an algorithm list

---

## 12. File Uploads

### Check
- Type checked by content, not extension or the client's type
- Size limit set
- Stored private; served through a controller with `authorize`
- File name not used as a path
- Inline disposition not used for user files

---

## 13. Open Redirect

### Vulnerable
```ruby
redirect_to params[:return_to]
redirect_back(fallback_location: root_path)
```

### Secure
An allowlist of paths, or a token that maps to a stored destination. A referrer is never trusted.

---

## 14. Weak Cryptography and Randomness

```ruby
Digest::MD5.hexdigest(password)     # weak
token = rand(10**20).to_s           # predictable
```

Secure: `has_secure_password` (bcrypt) for passwords, `SecureRandom.hex` or `generates_token_for` for tokens, SHA-256 for other digests. Check for ECB, static IVs and hardcoded keys.

---

## 15. XXE

```ruby
Nokogiri::XML(params[:xml])          # entities expanded by default in older setups
Nokogiri::XML(params[:xml]) { |c| c.nonet }
```

Check SVG uploads and SOAP endpoints too.

---

## 16. Mass Assignment

```ruby
@user.update(params[:user])          # vulnerable
@user.update(user_params)            # with permit! or unlisted fields, still vulnerable
```

Strong parameters list each field. Check for `permit!` and for fields like `role`, `admin`, `owner_id`.

---

## 17. Rails-Specific Checks

- `config.secret_key_base` or the session secret in source
- `config.hosts` empty in production (host header)
- `force_ssl` off in production
- `consider_all_requests_local` true in production
- `protect_from_forgery` skipped (`skip_forgery_protection`)
- `filter_parameters` missing `password`, `token`, `secret`
- `Rails.application.credentials` vs ENV secrets in code
- Rack::Attack or `rate_limit` absent on login, OTP and reset

---

## 18. API Security

Missing authentication, broken object authorization, excessive data exposure (`render json: user` with every column), no rate limit, mass assignment, JWT flaws. See `api-security.md`.

---

## 19. Business Logic and Race Conditions

- Prices, discounts and totals computed from client values
- A balance check and a deduction in separate statements
- A one-use coupon or OTP without a unique index or a lock
- Negative quantities accepted

Check: `with_lock`, `update_counters`, unique indexes, idempotency keys.

---

## 20. Logging and Information Disclosure

- `Rails.logger` lines with passwords, tokens or authorization headers
- `rescue => e` followed by `render json: { error: e.message }` or the backtrace
- `log_level = :debug` in production
- `inspect` or `to_json` of a model with secret columns

---

## 21. Useful Search Keywords

```text
params[
request.headers
html_safe
raw(
render inline:
ERB.new
system(
\`
IO.popen
find_by_sql
where("
order(params
YAML.load
Marshal.load
redirect_to
send_file
Net::HTTP
permit!
skip_before_action
Digest::MD5
rand(
```

---

## 22. Quick Review Flow

| Step | Action |
|---|---|
| 1 | Run `kit security`, `kit check`, semgrep |
| 2 | For each sink finding, name the source |
| 3 | Trace the path; name any sanitizer |
| 4 | Check authentication and authorization on the route |
| 5 | Decide exploitability; state the impact |

---

## Applied in rails_ai_agents

- Sinks: `.claude/kit/lib/security.rb` (sections 3 to 16 map to its sink list).
- Rules: `.claude/rules/secure-coding.md`, `web-security.md`, `api-security.md`.
- Review: `security-audit` "Secure Code Review Method".
