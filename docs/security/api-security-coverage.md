# API security coverage: from the pentesting reference to the kit

Status: P1 to P4 implemented on branch requirements_kit_handover; P5 open (decisions below). See section 7 for what was changed and where it is tested.

Source: `PentestingEverything/API Pentesting`. Its ten OWASP API Top 10 (2023) write-ups, its REST and GraphQL guides and its mass-assignment cheatsheet were read. Its 15 reference PDFs were not read.

## 1. What it is

The reference gives, for each API risk: the conditions that make it possible, where to find it, how to test it, and how to fix it. This page maps each risk to the stage where it can be stopped:

| Stage | Who acts | Cheapest place to catch a risk |
|---|---|---|
| **Design** | requirements kit writes the contract; `kit contract` and `kit stories` check it | a missing `security` field is caught before any code |
| **Development (RED)** | `rspec-agent` writes the spec the task must pass | a spec that another user cannot read the object is written first |
| **Development (GREEN, CLEAN)** | the implementing agent, with its rules in `.claude/rules/` | strong parameters, outbound-call rules and the rate limit are in the rule the agent loads |
| **Review** | `security-audit`, `code-review`, the gate `kit check` | static findings (Brakeman), dependencies (bundler-audit), and the API checks |

The reason for stages: a finding caught in design costs a sentence; the same finding caught after release costs an incident.

## 2. The ten risks, and where each is covered

| Risk (OWASP API 2023) | Design | Development | Review | In rails_ai_agents today |
|---|---|---|---|---|
| **API1 Broken Object Level Authorization** (BOLA) | every operation with an object id names its owner rule | RED: a spec that user B cannot read, change or delete user A's object, and gets 404 | Pundit `Scope` and `authorize` check per action | partly: `policy-agent` and `policies.md` require a Scope and tests for every role; no rule asks for the cross-user spec |
| **API2 Broken Authentication** | every operation declares its `security` scheme | RED: login, token and reset flows reject an expired or altered token; reset tokens are long and single-use | JWT: the algorithm is pinned and claims checked; rate limit on login | partly: `authentication-flow` (has_secure_password, reset tokens); no JWT rule, no login rate limit |
| **API3 Broken Object Property Level Authorization** (includes mass assignment) | response schema lists the fields; request schema lists the writable ones | RED: a request with extra fields (`role`, `admin`) must not change them | strong parameters reviewed per controller | partly: strong parameters in `controllers.md`; the test that proves it is not required |
| **API4 Unrestricted Resource Consumption** | every list parameter (`per_page`, `limit`) has a `maximum`; uploads have a size limit | RED: a page size above the maximum is refused | `rate_limit` on every API endpoint | weak: one line in `controller-agent`; the kit does not check it |
| **API5 Broken Function Level Authorization** (BFLA) | admin operations are marked, and their `security` names the role | RED: a normal user gets 403 on an admin operation, for every HTTP method | Pundit policy per action; no admin route outside a namespace with its own check | partly: policies test every role; no check that an admin route is in its own namespace |
| **API6 Unrestricted Access to Sensitive Business Flows** | a story marks the flow sensitive (purchase, OTP, coupon, invite) | RED: the flow has a per-user limit and a cooldown | rate limit, CAPTCHA or device checks, alert on abnormal use | not covered |
| **API7 Server Side Request Forgery** | a story that fetches a URL names the allowed hosts | RED: loopback, metadata and private addresses are refused | static: no fetch of a user-given URL without an allowlist | not covered; Brakeman flags some unsafe calls but not an allowlist |
| **API8 Security Misconfiguration** | — | config spec: `force_ssl`, CORS origins, no stack traces in production | `security-audit` config section; CORS and headers added | partly: `force_ssl` and CSP are in `security-audit`; no CORS, no TRACE/OPTIONS check |
| **API9 Improper Inventory Management** | the contracts list every route; a route not in them is named | — | `kit routes` compared with the contracts (drift check, see the brownfield scope page) | not covered; the drift check is future scope |
| **API10 Unsafe Consumption of APIs** | every outbound API the story uses names its contract | RED: upstream data is validated against its schema; a redirect is not followed blindly; a timeout is set | the outbound client has a timeout and a size limit | not covered |

Cross-cutting, from the cheatsheets:

| Item | Where it lands | Today |
|---|---|---|
| Mass assignment (cheatsheet) | same as API3 above | strong parameters only |
| GraphQL (guide) | applies only if a GraphQL endpoint is designed; then introspection off in production, query depth and cost limits, batching limits | not covered; no GraphQL in the stack today |
| REST enumeration (guide) | `kit routes` and the contracts show what is exposed | the contract is the list; no check that it is complete |

## 3. What already exists, and what is missing

| Exists | Where |
|---|---|
| Brakeman and bundler-audit | `security-audit` skill, Step 1 |
| Pundit policies, Scope, `permitted_attributes` | `policy-agent`, `policies.md` |
| Strong parameters | `controllers.md` |
| `rate_limit` mention | `controller-agent` |
| `force_ssl`, CSP, filtered parameters | `security-audit` checklist |
| OWASP Top 10 **web** patterns | `security-audit` |
| Contracts with `operationId` and responses | `kit contract`, `kit stories` (this session) |

Missing:

1. **No OWASP API Top 10 review.** `security-audit` is written for the web Top 10. The API risks in section 2 are not in it.
2. **No check that a contract declares security.** A contract operation with no `security` is accepted today.
3. **No check that a list parameter is bounded.** A `per_page` with no maximum is accepted.
4. **No security test requirement in RED.** `rspec-agent` writes the spec for the feature, not the abuse case (another user, extra fields, a huge page).
5. **Brakeman is not in the gate.** `kit check` runs RSpec, RuboCop and rails_best_practices. Brakeman runs only when the review skill is asked.
6. **No rule for outbound calls, JWT, API keys, CORS or rate limits.**
7. **No business-flow marker** in the story template.

## 4. How to improve the foundation

Ordered by value and by how much is deterministic. Each item says where it goes, so the change is made once in the right layer.

### P1: make the contract carry the security decision (deterministic, kit code)

Extend `ApiContracts` so that `kit stories` and `kit contract` report, per operation:

| Check | Reason | Risk |
|---|---|---|
| operation has `security` (or `security: []` written on purpose for a public operation) | an undeclared operation is an undeclared decision | API2, API5 |
| every integer or list parameter in `parameters` has a `maximum` (or `maxItems`), and `per_page` / `limit` names one | an unbounded page is a resource attack | API4 |
| every 2xx response has a `schema`, and object schemas state `additionalProperties` | an unlisted field can leak | API3 |
| an operation whose path has `{id}` names an owner rule in its `description` or `x-owner` | BOLA needs an owner stated somewhere | API1 |

These checks read only the contract. They fail the plan, like the existing ones.

### P2: put the abuse case in the RED spec (rules and agents)

Add a path-scoped rule `.claude/rules/api-security.md` for `app/controllers/**`, `spec/requests/**`, and `app/services/**` that outbound calls touch. It states, once:

- BOLA: for every operation with an object id, a request spec with a second user asserting 404 (or 403, as the policy decides).
- Mass assignment: a request spec sending `role`, `admin` and `verified` and asserting they are unchanged.
- Bounds: a request spec sending a page size over the maximum and asserting the response is refused or capped.
- Outbound calls: timeout set; no redirect followed unless allowed; response validated against the contract before use; URLs given by users checked against an allowlist.

`rspec-agent` loads the rule; the RED step must contain these examples for the operations the story names. `kit run red` already refuses a spec that passes before the code exists, so a missing abuse case shows up as a spec that does not test anything new.

### P3: gate the review (deterministic, kit code)

- Add `bin/brakeman --no-pager --quiet` and `bundle exec bundler-audit check` as an optional step of `kit check`, run when the gem or the binary is present, the same way `rails_best_practices` is.
- Add `kit security`: a static scan for risky sinks in the changed files: `URI.open`, `open(`, `Net::HTTP` with a variable host, `redirect_to params`, `params` reaching `constantize` or `send`, `YAML.load`, `Marshal.load`. It prints what it finds and decides nothing ("scripts compute, agents decide").

### P4: an OWASP API section in the review skill (agent knowledge)

Add a section to `security-audit` for the ten risks, using the same Finding shape it already uses (Vulnerability, Location, Risk, Fix). Keep the web Top 10 section. The API section names the contract, the spec and the rule each risk lives in, so a review finding points back to where it should have been stopped.

### P5: decisions that need a person

| Decision | Options | Recommendation |
|---|---|---|
| Authentication for the API | session cookies; JWT; API key; OAuth | state one in the contract's `securitySchemes`; the kit then checks every operation uses it |
| JWT rules | a library, algorithm pinned, expiry, audience | pin the algorithm in config; never accept `none` |
| Rate limiting | Rails `rate_limit` per controller; Rack::Attack for IP and token limits | Rails `rate_limit` on every API controller first; Rack::Attack when a gateway is in front |
| Sensitive business flows | a story field, or a list in `config` | a story field `Sensitive flow: yes`, which the contract check turns into a required rate limit |
| GraphQL | adopt it or refuse it | refuse in the contract checks until a GraphQL decision is made |

### What not to do

- Do not add a scanner that runs against a live system from the kit. Active testing (fuzzing, attack traffic) belongs to an authorized engagement, not to the build loop.
- Do not treat the pentest material as rules to copy word for word. Each rule here is ours, written for Rails and this kit, in our own words.

## 5. Order of work

1. P1: contract checks, in `ApiContracts` and `kit stories`. Small, tested like the rest.
2. P3: Brakeman and bundler-audit in `kit check`. Small.
3. P2: the `api-security` rule and the RED requirement. Changes `.claude/`, so it is done as single, reviewed edits.
4. P4: the review section.
5. P5 decisions, then the matching rules.

## 7. Implemented

| Step | What changed | Where |
|---|---|---|
| P1 contract checks | each operation must declare \`security\`; a list parameter needs a maximum; a 2xx response with content needs a schema; a path with an id needs \`x-owner\` | \`kit/lib/api_contracts.rb\`, reported by \`kit stories\` and \`kit contract\` |
| P1 JWT example | the algorithm is pinned in the \`api-versioning\` example | \`skills/api-versioning/SKILL.md\` |
| P2 abuse cases | the \`api-security\` rule; RED specs must carry the second-user, extra-field and size cases | \`rules/api-security.md\`, \`agents/rspec-agent.md\`, \`agents/policy-agent.md\`, \`agents/controller-agent.md\`, \`agents/service-agent.md\`, \`rules/controllers.md\`, \`rules/policies.md\` |
| P3 gate | \`kit check\` runs Brakeman (High-confidence warnings fail) and bundler-audit when present | \`kit/lib/check.rb\` |
| P3 scan | \`kit security\`: the risky calls in code, reported and not decided | \`kit/lib/security.rb\` |
| P4 review | an OWASP API section in \`security-audit\`; \`code-review\` and the orchestrator's review step point to it and to \`kit security\` | \`skills/security-audit/SKILL.md\`, \`skills/code-review/SKILL.md\`, \`commands/orchestrate.md\` |

Not done (P5, decisions): the authentication scheme, the JWT policy beyond the algorithm pin, the rate-limit store (Rails \`rate_limit\` or Rack::Attack), the sensitive-flow story field, and GraphQL.

Not done (API9): the route-against-contract comparison, which belongs to the brownfield drift check.

## 6. Not read yet

- The 15 PDFs under `References/`. They should be read for anything the ten write-ups do not cover, for example the API Security Checklist and "API Penetration Examples".
- The top-level `README.md` of the pentesting folder (23 KB), beyond its headings.
