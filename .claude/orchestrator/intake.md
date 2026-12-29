# Intake: what `/orchestrate` reads

Three inputs come from the Sprint Planner: the sprint plan, the user stories and the use cases. `.claude/kit/kit stories <sprint plan>` reads all three and checks them; nothing here is left to judgment.

## Sprint plan

One Markdown file, for example `requirements/sprints/sprint-12.md`:

```markdown
# Sprint 12: Order archive

Stories: requirements/user-stories
Use cases: requirements/use-cases

1. US-003
2. US-001 Archive a paid order
3. US-004
```

| Part | Rule |
|---|---|
| Title | The first `# ` heading. Without one, the file name |
| `Stories:` | Folder of the story files. Optional; default `requirements/user-stories`, else `requirements/04-stories` |
| `Use cases:` | Folder of the use case files. Optional; default `requirements/use-cases`, else `requirements/03-usecases` |
| `API:` | Folder of the [contracts](#api-contracts). Optional; default `requirements/api`, else `requirements/11-api-design` |
| `Data:` | Folder of the [data model](#data-model). Optional; default `requirements/data-model`, else `requirements/07-data-model` |
| `## Approval Gate` | Optional. When the plan has this section, its `- Status:` must be `APPROVED`, and every story not `Done` needs a pinned manifest (below) |
| Build order | Every list line that starts with a story id, top to bottom. `1.`, `-`, `*` and `- [ ]` all count. Text after the id is ignored. A plan with a table whose header has `kind` and `id` is read from its rows instead; its lists are then notes |

The requirements kit's own sprint file, `requirements/04-stories/sprints/Sprint-1.md`, is such a plan. The stories, contracts and data model are read where they stand; nothing is copied for a sprint.

**The order of the list or table is the order of building.** The gateway never reorders it. Without a plan file, `/orchestrate US-003 US-001` builds those stories in that order from the default folders.

## User story

One file per story, named `US-<number>-<title>.md`, anywhere under the stories folder. The format is [user-story-template.md](../../.specify/templates/user-story-template.md), the one `/user-story` writes. The gateway reads these fields:

| Read | From | Used for |
|---|---|---|
| Title | the heading `# US-003: Archive a paid order` | reports |
| `Status` | the field table | `Done` means built already: the story is skipped and may be needed by others |
| `Dependencies` | the field table: story ids, or `None` | the stories this one **needs** |
| `Use Cases` | the field table: use case ids, or `None` | the use cases this one **realises** |
| `Story Points` | the field table | shown at approval |
| `API Operations` | the field table: operationIds, `Pending` or `None` | the [contracts](#api-contracts) the story builds or calls |
| `Data Entities` | the field table: table or collection names, or `None` | the [data model](#data-model) the story uses |

```markdown
| Field | Value |
|---|---|
| Story ID | US-003 |
| Story Points | 3 |
| Status | Ready |
| Dependencies | US-001 |
| Use Cases | UC-01, UC-02 |
| API Operations | archiveOrder |
| Data Entities | orders |
```

### Manifest

Optional: `US-003-<title>.manifest.yaml` beside the story file, written by the requirements kit. Its `state:` must be `pinned`: a person approved the story and the files it cites are fixed. `draft` or `stale` stops the plan. A story that is `Done` is not checked.

The kit reads the recorded state only; it does not compare the cited files. In the requirements repository, refresh the manifests before a sprint is handed over, so that a changed source shows as `stale`.

The rest of the story (narrative, rules, scenarios) is read by `story-readiness` and by `/sdd:specify`, not by the kit.

## Use case

Use cases in IEEE 830 form live under the use cases folder. An id is found in either place:

- a file whose name starts with the id: `UC-01-archive-order.md`
- a heading that starts with the id, in any Markdown file of that folder: `### UC-02: Restore an archived order`

So one file per use case and one requirements document with many use cases both work. The document `/srs` writes goes in this folder when its use cases are to be traced.

## API contracts

Optional. The OpenAPI 3.1 contracts written by the requirements kit, in `requirements/api` (or the folder the plan names with `API:`): one file per service or resource, as `*.yaml`, `*.yml`, `*.json`, or a tech spec `*.md` with fenced `yaml` or `json` blocks that hold an OpenAPI document. A `$ref` may point into another file of the folder, such as `_shared.openapi.yaml#/components/schemas/Order`. OpenAPI 3.0.x is named as a problem.

| Part | Rule |
|---|---|
| `openapi` or `swagger` | `openapi: 3.1.x` or `3.2.x`, or `swagger: "2.0"`. Any other version is a problem |
| `info` | `title` and `version` |
| `paths` | every operation has an `operationId`, unique across the folder, and `responses` |
| Story field `API Operations` | the operationIds the story builds or calls, comma-separated; `Pending` while the API is not designed; or `None` |

```markdown
| API Operations | archiveOrder, listArchivedOrders |
```

- An operation a story names must exist in the contracts.
- `Pending` stops the plan: the story is not built before its API is designed.
- A contract operation that no story names is a problem: nothing is specified for nothing. A story of a later sprint counts too, from its file or from `delivers:` and `calls:` in `backlog-index.md` of the stories folder.
- The folder `history/` and a YAML file beside a JSON file of the same name are not second definitions.
- A contract problem stops the plan like any other problem.

The gateway reads one operation with `.claude/kit/kit contract <operationId>`: method, path, parameters, request body and responses, with local `$ref` values resolved. The handoff carries it under `## Contract`. The kit does not validate a response against the contract; the request spec does, see [contracts.md](contracts.md).

## Data model

Optional. The data model written by the requirements kit, in `requirements/data-model` (or the folder the plan names with `Data:`). Two forms, both read as text:

| Form | File | Entity | Used for |
|---|---|---|---|
| SQL, PostgreSQL | `*.sql`, or a tech spec `*.md` with fenced `sql` blocks | each `CREATE TABLE` | migrations and models |
| Data dictionary, Markdown | `*.md` | each table whose header is `| Entity | Attribute |`, the names in its first column | migrations and models |
| Entity diagram, PlantUML | `*.puml` | each `entity`, `class` or `table` block | migrations and models |
| JSON Schema, a document | `*.schema.json` | its `title` | a document store, if the project has one |

Story field `Data Entities`: the table or collection names the story uses, comma-separated, or `None`.

- An entity a story names must exist in the data model, by its own name or by its table name: `loan_decisions` finds the entity `LoanDecision`. A dictionary may state the table, `StaffMember (staff)`; else the Rails rule gives it.
- An entity that stands in a diagram and in a data dictionary is one entity, shown with both texts.
- A table with no story is not a problem: join tables and support tables are not stories' own.
- A file without a title, a file that is not JSON, or a name defined twice in the same form is a problem.

The gateway reads one entity with `.claude/kit/kit model <name>`: its kind, file and statement or schema. The handoff carries it under `## Data model`.

The Rails application runs on PostgreSQL. A document schema is checked like any other input but nothing implements it until the project chooses a document store.

## Checks

`kit stories` exits with 1 and lists every problem when:

| Problem | Meaning |
|---|---|
| `has no story file` / `has N story files` | an id in the plan has no file, or more than one |
| `is listed N times in the sprint plan` | the same story twice |
| `is placed before US-x, which it needs` | the order conflicts with a `Dependencies` link. The plan is not reordered: the Sprint Planner fixes it |
| `needs US-x, which has no story file` | a link to a story that does not exist |
| `needs US-x, which is not in this sprint and not Done` | the needed story is neither built nor planned before this one |
| `realises UC-x, which has no use case` | a link to a use case that does not exist |
| `circle of stories that need each other` | US-a needs US-b needs US-a |
| `the sprint plan is not approved` | its Approval Gate has another status than `APPROVED` |
| `is not pinned` | the story's manifest is `draft` or `stale`, or is missing although the plan has an Approval Gate |
| `has API Operations Pending` | the API of the story is not designed yet |
| `uses API operation X, which is not in requirements/api` | a story names an operation the contracts do not define |
| `is in requirements/api/... but no story uses it` | a contract operation no story names |
| `declares no security`, `has no maximum`, `has no schema`, `has a path parameter and no owner` | a contract operation leaves a security decision unstated (see `.claude/rules/api-security.md`) |
| `the sprint plan lists no stories` | no list line starts with a story id, and no table of the plan has one |

While one problem is open, no run starts and no code is written.

## Output

```text
sprint: Sprint 12: Order archive
plan: sound, 3 stories in build order
stories[3]{order,id,title,status,points,needs,use_cases}:
  1,US-003,Create an order,Ready,3,none,UC-01
  2,US-001,Archive a paid order,Ready,3,US-003,UC-01 UC-02
  3,US-004,Restore an order,Draft,2,US-001,UC-02
```
