# Future scope: brownfield projects

Status: not started. This page records what brownfield work needs, so that the greenfield design in [API and data contracts](../architecture/api-and-data-contracts.md) is extended on purpose and not by accident.

## 1. What it is

A **greenfield** project starts from nothing: the requirements kit writes the stories, the contracts and the data model, and rails_ai_agents builds them. The current design assumes this.

A **brownfield** project already has code, a database and users. It falls into two cases:

| Case | State of the Rails application | Example |
|---|---|---|
| Partially developed | some stories are built, others are not; the contracts and the schema are half written | a sprint in the middle of a release |
| Fully developed, next phase | the application is live; the next phase adds stories on top | Phase 2 of a product that already has customers |

In both cases the requirements kit must produce designs that fit what already exists, and rails_ai_agents must build against those designs without breaking the live system.

## 2. Why it needs its own design

The current design assumes the repository and the design start together. Brownfield breaks four assumptions:

1. **The code is the first source of truth.** The Rails routes, `db/schema.rb` and the models exist before any contract. A contract written from the requirements can disagree with them, and nothing today detects this.
2. **Some stories are already built.** A story whose status is `Done` is skipped, and a story may depend on one. That covers only the simplest case. It does not say whether the built code still matches the new design.
3. **Changes are migrations on live tables.** A new column on `orders` is not a new table. The data model must describe a change, and the migration must be safe for rows that already exist.
4. **Contracts are in use.** A published endpoint has clients. Changing its response is a breaking change, and the requirements already keep an API version archive (`11-api-design/history/`, versions `v2`, `v3`, ...). The kit does not yet enforce that rule.

## 3. What already works, and what does not

| Area | Works today | Missing |
|---|---|---|
| Stories | `Done` stories are skipped; a story may need a `Done` story | no check that a `Done` story still matches the current design |
| Routes | `kit routes` lists the application's routes | not compared with the contracts |
| Schema | the `CREATE TABLE` design is read | not compared with `db/schema.rb` or with the migrations already applied |
| Contracts | one operation per id, checked for uniqueness in the folder | no versioning rule, no breaking-change check, no comparison with the code |
| Data model | entities are checked by name | a change (new column, changed type) is not described as a change |

## 4. How it could work

Five parts, from the least to the most risky. Each can ship on its own.

**4.1 Reverse-engineer the current state into the same folders.** A command writes `requirements/api/` and `requirements/data-model/` from the running application: routes and their parameters from `kit routes` and the controllers, tables from `db/schema.rb`. The output is marked as extracted, not designed, so no one mistakes it for an approved design.

**4.2 Drift check.** `kit stories` compares each contract operation and each entity with what the application has. A difference is a problem for the story that names it: the design says one thing, the code another. The check reports; it never edits the design or the code.

**4.3 Change descriptions.** A brownfield story states what changes, not only what it adds: `ADD COLUMN archived_at timestamptz`, or `CHANGE response of archiveOrder: add field archived_by`. The kit reads these as a delta against the extracted state. A migration task receives the delta, not the whole table.

**4.4 Versioning and breaking changes.** An operation that already has clients keeps its id and its path; a breaking change moves to a new version, as the requirements archive already does (`v2`, `v3`). The kit refuses a contract change that removes or renames a field of an operation whose story is `Done`, unless the story names a new version.

**4.5 Safe migrations on live data.** A migration on an existing table must be reversible and must not lock it for long. A check flags a migration that adds a `NOT NULL` column without a default, or drops a column still named by a contract. This follows the rules already in `.claude/rules/` for migrations.

## 5. Open decisions

| Decision | Options | Recommendation |
|---|---|---|
| Source of truth when the design and the code disagree | the design; the code | the design wins for new stories; the drift check blocks the sprint until a person says which is right |
| Who extracts the current state | the kit in rails_ai_agents; the requirements kit | the kit, because it already reads the application |
| Breaking changes | refuse; allow with a version bump | allow only with a new version, never a silent change |
| Extracted designs | committed to `requirements/`; kept outside it | committed, marked `extracted` in their header, so the history is visible |
| How far the drift check goes | routes and tables only; also parameters and response fields | routes and tables first; response fields after the first project has used it |

## 6. Dependencies

- The requirements kit must write **deltas** as well as full designs. Today it writes full designs.
- The bundle export described in the cross-repository handoff (a pinned snapshot per sprint) must carry the extracted state with its hashes, so that a build repository can prove what it built against.
- The Rails application must be on PostgreSQL with a `db/schema.rb` that is current. A project with a stale schema file needs a migration step first.

## 7. Not in scope

- A migration from another framework into Rails.
- Automatic repair of drift. A person decides which side is right.
- A new frontend. The kit builds the application that exists.

## 8. How it will be verified, when started

- A sample Rails application with a known schema and routes: the extraction must reproduce them exactly.
- A deliberate drift (a column the design does not name): the sprint plan must stop with a named problem.
- A breaking change to a `Done` operation without a version: the plan must refuse it.
