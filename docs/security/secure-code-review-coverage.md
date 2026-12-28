# Secure code review: what was taken and where it lands

Status: built on requirements_kit_handover, except where a row says otherwise. Source: `PentestingEverything/Secure Code Review/`.

## What the source holds

| File | Used for |
|---|---|
| `README.md` | the 26-item common-vulnerability list (the categories) and the checklist |
| `vuln-linux_rg.md` (and the grep and PowerShell variants) | 47 grep patterns, one per category; used as the sink list for `kit security` |
| `SAST-python.md`, `SAST-java.md` | the taint model: sources, flow, sinks, sanitizers, and secure forms for each sink |
| `InsecurFun.md`, `Challenge.md` | vulnerable and fixed examples; used to check the sinks |
| `Sonar-scan.md`, `TroubleShoot.md`, `Handy-command.md` | tool setup and shell helpers; not code rules |
| `SAST-Kotlin.md` | Kotlin and Java backend components; applies only if the repository has that code |
| `References/*.pdf` | not read |

## Where each part lands

| Part | Lands in |
|---|---|
| Taint model (sources, sinks, sanitizers) | `security-audit` "Secure Code Review Method", step 2 |
| Development standard per category | `rules/secure-coding.md` (new) |
| Ruby-relevant grep patterns | `kit/lib/security.rb`: deserialization, TLS verify, temp path, archives, secrets in logs, debug logging, ReDoS, check-then-use, backtraces, skipped authentication, object by id, provider key shapes |
| Category to check table | `security-audit` "Category check" |
| Development pointers | `agents/`: controller, service, query, model, migration, job, mailer, rspec, form, stimulus (each has a "Secure Coding" section) |
| Review pointers | `skills/code-review/SKILL.md`, `commands/orchestrate.md` (review step) |

## Not applied, with the reason

- **C and C++ memory categories** (buffer overflow, integer overflow): no C or C++ in this stack.
- **Java and Kotlin sinks** (`ObjectInputStream`, `DocumentBuilderFactory`, `ProcessBuilder`): the stack is Ruby on Rails. Applies only if such code is added.
- **Windows PowerShell and Linux grep variants**: the same patterns as the Ruby sinks; the kit's Ruby scanner replaces them.
- **Dockerfile, Kubernetes, Terraform, CI pipelines**: deployment; not in the build loop. The checklist names them as not applicable to application code.
- **SonarQube and the scanner set** (semgrep, gitleaks, trufflehog, osv-scanner): named in the audit method as tools to run; not installed by the kit.

## Not verified

- The grep patterns were written for other languages; each Ruby sink here was tested against a fixture, not against a real Rails application.
