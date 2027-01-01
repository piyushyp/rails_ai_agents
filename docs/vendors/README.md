# Vendors in rails_ai_agents

This README describes how the kit uses third-party material at each stage of its work, how that material reaches the kit's agents, and what is wired today versus what is still to be connected. The entries live in `.claude/vendors.yaml`; the tool is `.claude/hooks/vendors.rb`; the rule the agents follow is `.claude/rules/vendors.md`.

## 1. Two kinds of vendor

| Kind | Section | What happens to it | Who uses it |
| --- | --- | --- | --- |
| Reference repository | `vendors` | Cloned, unchanged, into `.claude/vendors/<name>`. Nothing is linked. | An agent reads one file of it at a stage. |
| Skill repository | `skills` | Each enabled skill is linked into `.claude/skills/vendor--<skill>` (a symlink, git-ignored). | Claude Code loads the skill by its description. An agent can use it only by reading its file. |

Every entry says under `use:` how it is used. An entry without a complete `use:` is neither cloned nor linked.

| Mode | Kind | Fields | Meaning |
| --- | --- | --- | --- |
| `tandem` | vendors | `stage`, `read`, `when` | The named file is read at that stage, for that work. |
| `inject` | skills | `parts`, `when` | The enabled skills are offered to Claude Code, which loads them by description. |

## 2. The stages

The vendor entries use three stages: `plan`, `implement` and `review`. The kit's flows use other names, so this table is the mapping the kit follows. The mapping is in `.claude/orchestrator/routing.md`, section Vendor stage map, and the code reads it through `kit run guidance`.

| Vendor stage | Where it happens | Who reads the vendor file |
| --- | --- | --- |
| plan | `/orchestrate` Step 3 (readiness) and Step 5.2 (`/sdd:specify`, `/sdd:plan`, `/sdd:tasks`; the small flow `/sdd-change:*`). Any feature asked for in words, before a command runs. | The main session, before it runs the command. |
| implement | `/orchestrate` Step 5.3: the RED handoff to `rspec-agent` and the GREEN handoff to the agent that `routing.md` names. | The agent, because the gateway names the file under `Guidance` in the handoff. |
| review | `/orchestrate` Step 5.3: CLEAN (`lint-agent`), REFACTOR (`tdd-refactoring-agent`), the end-of-story `database-reviewer`, and the review skills (`code-review`, `security-audit`, `accessibility-review`). | The reviewer named in the handoff, or the main session. |

## 3. What each vendor gives at each stage

| Vendor | Mode | plan | implement | review |
| --- | --- | --- | --- | --- |
| axi | tandem | A task adds or changes a script, rake task, hook, CLI or MCP tool: read `SKILL.md` | Writing the output, errors, flags or exit codes of such a tool | The diff touches such a tool |
| rails_best_practices | tandem | The feature adds or changes models, controllers, views, routes, mailers or migrations: read `README.md` | A warning needs explaining: read the review file named after its practice | The diff touches `app/`, routes or `db/`: read `README.md` |
| cloudflare_security_audit | tandem | none | none | `security-audit` runs: it reads the review method, the attack classes and the topic files that fit the code. No other agent reads them |
| ui-ux-pro-max, ui-styling | inject | Any screen is designed or styled | Any screen is built, styled or restyled | A screen is reviewed for layout, colour and type |
| ux-ui-agent (xias) | inject | Any screen is designed: `design-doctrine` first, then `design-screen` | Building: `design-component`, `design-code`, `design-tokens`, `ux-writing` for copy, `data-dashboard` for dense screens | `design-review`, `a11y-audit`, `design-qa`, `performance` |
| unslop-anything | inject | A new screen is planned against generic patterns | A screen or text is written or changed | A screen or text looks generic or machine-made |

The skill rows say when a skill is useful. The kit's own rules still decide what is built, and the kit wins where a skill conflicts with one of them.

The rails_best_practices gate is separate from this table. The `CLEAN` step runs `.claude/kit/kit practices` when the application has the gem; the vendor only explains what a warning means. See `.claude/rules/rails-best-practices.md`.

## 4. How the kit's agents get vendor material

Three facts shape everything in this section:

1. **An agent starts with an empty context.** It knows only its handoff (`.claude/orchestrator/contracts.md`). Vendor knowledge reaches it only through the handoff's `Guidance` section, as a file path and the reason to read it.
2. **Agents cannot start agents, and their tools do not include a skill tool.** The agents' tool lists are `Read, Write, Edit, Glob, Grep, Bash` (`database-reviewer` the same; `implementation-agent` adds `Agent`). An agent therefore reads a vendor skill's `SKILL.md` by path. It does not invoke it.
3. **Only the gateway chooses.** The main session runs `/orchestrate`, and it alone decides what goes into a handoff. No agent picks a vendor for itself.

Which agent may be handed which vendor material:

| Agent | Vendor material it may be handed | When |
| --- | --- | --- |
| `rspec-agent` | none | Writes the spec; the spec is the contract |
| `model-agent`, `service-agent`, `query-agent`, `policy-agent`, `controller-agent`, `form-agent`, `presenter-agent`, `job-agent`, `mailer-agent`, `active-agent`, `migration-agent` | rails_best_practices review file or `README.md` | A task's files match the rails_best_practices plan or review rows |
| `viewcomponent-agent`, `tailwind-agent` | ux-ui-agent `design-doctrine` and `design-component` or `design-code`; ui-styling `SKILL.md` | Any ERB or component work |
| `stimulus-agent`, `turbo-agent` | ux-ui-agent `design-doctrine` only when the change alters what the user sees | Interaction and screen-state work |
| `lint-agent` | rails_best_practices review file for the warning it is fixing | CLEAN step, when a warning must be explained |
| `tdd-refactoring-agent` | axi `SKILL.md` when the refactor touches a script or tool | After each phase |
| `database-reviewer` | rails_best_practices `README.md` | End of a story that changed a migration |
| `main` (the gateway) | Every file in the apply table that matches the task | Before each handoff |

## 5. One story, end to end

Example: story US-003 "Create an order", which adds a model, a form and a screen.

1. **Classify (Step 1).** Sprint flow. The gateway runs `ruby .claude/hooks/vendors.rb status` so the apply table is in front of it. The apply table is only a reminder; the files come from `kit run guidance` (section 6).
2. **Readiness (Step 3, plan).** The readiness agent reads the story. No vendor file is needed.
3. **Specify and plan (Step 5.2, plan).** Before `/sdd:plan` runs, the main session reads the plan rows that match: the story adds a model and a form, so the rails_best_practices `README.md` applies. Ui rows apply because the story adds a screen.
4. **Tasks (Step 5.3).** Each task goes to its agent with the Guidance it needs:
   - T004 (model) gets the rails_best_practices review file only if a warning appears at CLEAN. Otherwise nothing is added.
   - T010 (form screen, `viewcomponent-agent`) gets `design-doctrine` and `design-component` by path, under Guidance.
   - T011 (styling, `tailwind-agent`) gets `ui-styling` by path.
5. **CLEAN.** `lint-agent` runs on the changed files. `kit run done` runs RuboCop and, when the gem is present, the rails_best_practices check.
6. **Review (after the story).** `database-reviewer` reads the migration with the rails_best_practices `README.md`. The main session runs `code-review` and `accessibility-review`. `unslop-anything` is run when a screen still reads as generic.

## 6. What is wired

The gateway takes its vendor files from code, not from memory:

1. `.claude/orchestrator/routing.md`, section **Vendor stage map**, holds the map: stage, task target, vendor file.
2. `kit run guidance <US-id> [task] --stage plan|implement|review` reads the map and prints the files that match the story or the task, each with `read` (present) or `missing; run sync`.
3. `/orchestrate` calls it before every handoff: plan before `/sdd:specify`, `/sdd:plan` and `/sdd:tasks`; implement before RED and GREEN; review before CLEAN and REFACTOR and at the end of the story. The printed files are named under Guidance in the handoff.
4. The SessionStart hook still syncs the vendors and prints the apply table, as a reminder of the reference files.
5. The skills linked into `.claude/skills` also reach the main session by their description.

What remains by design or still open:

- `cloudflare_security_audit` is not in the map. `security-audit` is its only reader and names the files itself (section Vendor Method of its `SKILL.md`), so the lint and refactoring agents never load them. Only documents are checked out: its audit scripts, baseline and CI gate are not part of the kit.
- An agent cannot invoke a vendor skill, because no agent has the Skill tool. It reads the skill's `SKILL.md` by path, as the handoff names it.
- The `/sdd:*` and `/sdd-change:*` commands do not call `kit run guidance` themselves. Run inside `/orchestrate`, the gateway passes the files in their inputs. Run on their own, they get no vendor guidance.
- The map matches words and paths. A story whose text uses none of the map's words gets no vendor file for that stage. Keep the words in `routing.md` current.

## 7. Commands

| Command | What it does | Changes files |
| --- | --- | --- |
| `ruby .claude/hooks/vendors.rb` or `... status` | Each vendor and skill: state and licence, enabled skills, the apply table, problems | No |
| `ruby .claude/hooks/vendors.rb sync` | Clones what is missing, moves to the pinned commit when it changed, links enabled skills, removes links no longer enabled | Yes: `.claude/vendors/` and `.claude/skills/vendor--*` |
| `ruby .claude/hooks/vendors.rb check` | Same as status, without network. Exit 1 on anything missing, not linked, stale, modified or unlicensed | No |

Exit codes: 0 ok, 1 something missing or wrong, 2 usage error. The SessionStart hook runs `session`: a `sync` that never blocks a session and, when something failed, adds one line for the person.

## 8. Adding, changing or removing a vendor

Adding, re-pinning and removing are the user's choice. The agent does not make them alone.

1. Read the repository at the commit you want. Check its licence file and the skills or files you need.
2. Add an entry to `.claude/vendors.yaml` with `url`, a full 40-character `ref`, and a complete `use:`. For a skill repository, list every upstream skill in `enable` or `off` with a reason.
3. Run `ruby .claude/hooks/vendors.rb check`. Fix every problem it names.
4. Run `ruby .claude/hooks/vendors.rb sync` and then `status`.
5. To re-pin, change `ref` and run `sync`. To remove, delete the entry, then delete its folder under `.claude/vendors/`.

## 9. Limits

- A vendor file guides the stage it is listed for. It is not a source of requirements or of rules; the kit's rules win on conflict, and the conflict is named in the report.
- Clones are read-only. Never run a script or install a package from `.claude/vendors/`.
- Every enabled skill's description loads into every session. Keep `enable` to what the kit uses.
- `sync` never moves a pin by itself. A stale pin is shown by `status` and `check`; updating it is a decision.
- Vendor material is read by people and agents; its own hooks, settings, rules, MCP servers and agents are never used.
