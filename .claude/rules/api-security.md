---
paths:
  - "app/controllers/**/*.rb"
  - "app/policies/**/*.rb"
  - "app/services/**/*.rb"
  - "spec/requests/**/*.rb"
  - "spec/policies/**/*.rb"
---

# API Security Conventions

Each rule answers a risk of the OWASP API Top 10 (2023), named in brackets. `kit security` and `kit contract` check some of them; `security-audit` reviews the rest. Coverage and the reasons: docs/security/api-security-coverage.md.

## Every operation states its security [API2, API5]
- The contract declares `security` on each operation, or `security: []` on purpose for a public one.
- An admin operation sits under an admin namespace with its own check. Deny by default.

## Every object id is checked against the caller [API1]
- For each operation with an object id, the RED spec includes a second user, who gets 404 for the first user's object, for every method the operation allows.
- `policy_scope` for lists; `authorize` for one object.
- Prefer unguessable ids where the id appears in a URL.

## Bind only what is permitted [API3, mass assignment]
- Strong parameters list the fields explicitly. Never `permit!`; never bind `params` to a model directly.
- The RED spec sends fields the client must not set (`role`, `admin`, `verified`, `owner_id`) and asserts they did not change.
- A response names its fields. No internal field leaves the API.

## Bound every size and count [API4]
- Every page, limit or size parameter has a maximum, in the contract and in the code.
- Every API controller uses `rate_limit`. Login, OTP and password reset get a stricter limit.
- The RED spec sends a size above the maximum and asserts it is refused or capped.
- Uploads have a size limit.

## Sensitive flows are limited and counted [API6]
- A story marked `Sensitive flow: yes` (purchase, coupon, invite, OTP) has a per-user limit and a cooldown in its service, each with a spec, and logs an alert line when the limit is hit.

## Never fetch a URL from input without an allowlist [API7]
- Hosts come from configuration, never from the request.
- Refuse private, loopback and link-local addresses. Do not follow a redirect unless its target is allowed.
- Every outbound call sets a timeout.

## Validate what comes back from another API [API10]
- Check an upstream response against its contract before use. Reject unexpected fields and types.
- Timeouts and size limits on every upstream call; TLS on; no blind redirect.

## Tokens [API2]
- Verify a token with an explicit list of algorithms. Never accept `none`.
- Check expiry and audience. Use short-lived access tokens and revoke them on logout.
- The scheme is the one the contract's `securitySchemes` declares.

## Configuration [API8]
- Production: `force_ssl`; CORS allows listed origins only; errors show no stack trace; TRACE and debug routes are off.

## Inventory [API9]
- Every route is in the contracts or it is removed.

## What checks these
- `kit contract`, `kit stories`: security, bounds, response schemas and owners in the contracts.
- `kit security`: the risky calls in the changed code. It reports; it decides nothing.
- `kit check`: Brakeman and bundler-audit, when the application has them.
- `security-audit`: the review, with its API section.
