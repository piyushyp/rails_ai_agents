# SAST notes in rails_ai_agents

The SAST notes for all four languages live in the pentesting reference folder, next to the Python, Java and Kotlin notes:

`PentestingEverything/Secure Code Review/`

| Language | Note (reference folder) | Applied in rails_ai_agents |
|---|---|---|
| Ruby (Rails) | `SAST-Ruby.md` (copy: [ruby.md](ruby.md)) | yes: `kit security` Ruby sinks, `rules/secure-coding.md`, `web-security.md`, `api-security.md` |
| JavaScript | `SAST-JavaScript.md` | no |
| TypeScript | `SAST-TypeScript.md` | no |
| Rust | `SAST-Rust.md` | no |

Only Ruby is applied in this kit. The other three notes are reference material and are not wired into the scanner or the rules.

Every grep pattern is a lead, not a finding. The reviewer traces source to sink and names any sanitizer (`security-audit`, "Secure Code Review Method").
