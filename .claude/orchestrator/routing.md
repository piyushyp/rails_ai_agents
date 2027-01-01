# Routing: which agent takes which task

The one table `/orchestrate` routes by. `.claude/kit/kit run tasks` reads it and writes the agent on every task in `run.json`, so the choice is made by this file and not by judgment.

## How a task is matched

- Rows are tried from top to bottom. The first row that matches wins.
- A path pattern matches when one of the file paths in the task line fits it (`**/` covers any depth).
- `word: text` matches when the task text contains a word that starts with that text, in any case.
- A task that matches no row goes to `general-purpose`.

## Table

| Task target | Agent |
|---|---|
| `spec/**/*` | `rspec-agent` |
| `db/migrate/*` | `migration-agent` |
| `app/models/**/*` | `model-agent` |
| `app/services/**/*` | `service-agent` |
| `app/queries/**/*` | `query-agent` |
| `app/policies/**/*` | `policy-agent` |
| `app/controllers/**/*` | `controller-agent` |
| `app/forms/**/*` | `form-agent` |
| `app/presenters/**/*` | `presenter-agent` |
| `app/components/**/*` | `viewcomponent-agent` |
| `app/jobs/**/*` | `job-agent` |
| `app/mailers/**/*` | `mailer-agent` |
| `app/views/*_mailer/**/*` | `mailer-agent` |
| `app/agents/**/*` | `active-agent` |
| `app/agent_tools/**/*` | `active-agent` |
| `app/views/agents/*/**/*` | `active-agent` |
| `app/javascript/controllers/**/*` | `stimulus-agent` |
| word: Turbo | `turbo-agent` |
| word: Tailwind | `tailwind-agent` |
| word: styl | `tailwind-agent` |
| `config/**/*` | `main` |
| `bin/*` | `main` |
| `Gemfile` | `main` |

## Agents that are not chosen from this table

| Agent | When the gateway calls it |
|---|---|
| `main` | Not an agent: the gateway does the task itself (routes, initializers, `bundle install`, `bin/rails db:migrate`) |
| `lint-agent` | CLEAN step of every task, on the files the task changed |
| `tdd-refactoring-agent` | After each phase, when its specs are green |
| `database-reviewer` | End of a story, when the story added or changed a migration |
| `implementation-agent` | Not used by the gateway: the gateway does its job (order, delegation, checks) itself |

## Vendor stage map

The vendor files a handoff names under Guidance, by stage. `.claude/kit/kit run guidance <US-id> [task] --stage <stage>` reads this table and prints the files that match:

- `plan`: the story as a whole, its title and its task descriptions. Named in the inputs of `/sdd:specify`, `/sdd:plan` and `/sdd:tasks`.
- `implement`: one task, its files and its description. Named in the RED and GREEN handoffs.
- `review`: one task's files, or every task of the story when no task is given. Named in the CLEAN and REFACTOR handoffs and at the end of the story.

Every row whose target matches prints its file, each file once. A target is a path pattern matched against the task's files, or `word: text` matched against its text. A file shown as `missing` is not cloned or linked yet: run `ruby .claude/hooks/vendors.rb sync`.

| Stage | Task target | Vendor file |
|---|---|---|
| plan | `word: model` | `.claude/vendors/rails_best_practices/README.md` |
| plan | `word: controller` | `.claude/vendors/rails_best_practices/README.md` |
| plan | `word: migration` | `.claude/vendors/rails_best_practices/README.md` |
| plan | `word: mailer` | `.claude/vendors/rails_best_practices/README.md` |
| plan | `word: route` | `.claude/vendors/rails_best_practices/README.md` |
| plan | `word: screen` | `.claude/skills/vendor--design-screen/SKILL.md` |
| plan | `word: page` | `.claude/skills/vendor--design-screen/SKILL.md` |
| plan | `word: script` | `.claude/vendors/axi/.agents/skills/axi/SKILL.md` |
| plan | `word: rake` | `.claude/vendors/axi/.agents/skills/axi/SKILL.md` |
| plan | `word: hook` | `.claude/vendors/axi/.agents/skills/axi/SKILL.md` |
| implement | `app/components/**/*` | `.claude/skills/vendor--design-doctrine/SKILL.md` |
| implement | `app/components/**/*` | `.claude/skills/vendor--design-component/SKILL.md` |
| implement | `app/views/**/*` | `.claude/skills/vendor--design-doctrine/SKILL.md` |
| implement | `app/views/**/*` | `.claude/skills/vendor--design-screen/SKILL.md` |
| implement | `word: tailwind` | `.claude/skills/vendor--ui-styling/SKILL.md` |
| implement | `word: styl` | `.claude/skills/vendor--ui-styling/SKILL.md` |
| implement | `word: script` | `.claude/vendors/axi/.agents/skills/axi/SKILL.md` |
| implement | `word: rake` | `.claude/vendors/axi/.agents/skills/axi/SKILL.md` |
| implement | `lib/tasks/**/*` | `.claude/vendors/axi/.agents/skills/axi/SKILL.md` |
| implement | `.claude/hooks/**/*` | `.claude/vendors/axi/.agents/skills/axi/SKILL.md` |
| review | `app/**/*.rb` | `.claude/vendors/rails_best_practices/README.md` |
| review | `config/routes.rb` | `.claude/vendors/rails_best_practices/README.md` |
| review | `db/migrate/**/*.rb` | `.claude/vendors/rails_best_practices/README.md` |
| review | `app/views/**/*` | `.claude/skills/vendor--design-review/SKILL.md` |
| review | `app/views/**/*` | `.claude/skills/vendor--a11y-audit/SKILL.md` |
| review | `app/views/**/*` | `.claude/skills/vendor--unslop-anything/SKILL.md` |
| review | `app/components/**/*` | `.claude/skills/vendor--design-review/SKILL.md` |
| review | `app/components/**/*` | `.claude/skills/vendor--a11y-audit/SKILL.md` |
| review | `app/components/**/*` | `.claude/skills/vendor--unslop-anything/SKILL.md` |

## Changing the table

- Add a row for a new layer or agent here, nowhere else.
- `/sdd:implement-subagents` and `implementation-agent` carry their own, older tables for use outside the gateway. They were left as they are; when the two differ, this file decides inside `/orchestrate`.
