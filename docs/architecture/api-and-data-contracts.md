# API and data contracts: how requirements reach the implementation

Status: implemented in the kit (see the test counts at the end). Owners: the requirements kit writes the contracts; rails_ai_agents reads and implements them.

## 1. What it is

The requirements kit (`requirement_engg_ai_agents`) designs three things before any code exists:

| Design | Form | Written to, in the rails_ai_agents repository |
|---|---|---|
| API contract | OpenAPI 3.1, YAML or JSON | `requirements/api/*.yaml` |
| Data model, relational | PostgreSQL `CREATE TABLE` statements | `requirements/data-model/*.sql` |
| Data model, document | JSON Schema, title = collection | `requirements/data-model/*.schema.json` |

rails_ai_agents does not design them. It checks that every story uses only what was designed, and it hands each agent the part of the design its task needs. The files are copied into the repository (or the folder is shared) so that the sprint plan, the stories and the design are checked together by one command, `kit stories`.

The folder can differ per sprint: a sprint plan names another folder with `API:` or `Data:`. Without that, the kit also finds the numbered folders the requirements kit writes (`requirements/11-api-design`, `requirements/07-data-model`, `requirements/04-stories`, `requirements/03-usecases`) and reads them where they stand. A story refers to its operations by operationId and to its entities by table name, and nothing is copied per story or per sprint.

## 2. Why it is needed

Before this change, the orchestrator read only stories and sprint plans. An agent that built an endpoint had to invent its paths, parameters and response shape, and nothing checked that the spec matched a design. Three failures followed from that:

- Two stories could name the same route with different shapes, and both would pass.
- A story could name a table that nobody designed, and the migration would invent its columns.
- A design could be written and never built, with no way to see it.

With the design as checked input:

- A story names its operations and entities; `kit stories` refuses a name that the design does not define. The plan stops before any code is written, which is where a wrong name costs least.
- An unused operation is reported, so a design is not written for nothing.
- An agent gets the exact operation or table it implements, with the references already resolved, rather than a summary of it.

## 3. How the story names them

Two fields in the story's field table (`.specify/templates/user-story-template.md`). Both default to `None`. `API Operations` says `Pending` while the API is not designed; `kit stories` then stops the plan.

| Field | Value | Example |
|---|---|---|
| `API Operations` | operationIds, comma-separated | `archiveOrder, listArchivedOrders` |
| `Data Entities` | table or collection names, comma-separated | `orders, order_events` |

```markdown
| Field | Value |
|---|---|
| Story ID | US-004 |
| Story Points | 3 |
| Status | Ready |
| Dependencies | US-001 |
| Use Cases | UC-02 |
| API Operations | archiveOrder |
| Data Entities | orders |
```

The names are the design's own. A story does not restate paths or columns; those live only in the design, so there is one place to change them.

## 4. API contracts in detail

**What the kit reads.** Every `.yaml`, `.yml` and `.json` file in the folder. For each path and method with an `operationId`, one operation.

**Checks, in `kit stories`:**

| Check | Why |
|---|---|
| `openapi` is `3.1.x` | the rest of the reading assumes 3.1 (for example, `$ref` beside siblings) |
| `info.title` and `info.version` present | a contract with no name cannot be referred to in a report |
| every operation has an `operationId` and `responses` | the story refers to the operation by id; the response shape is what the request spec asserts |
| an `operationId` is unique across the folder | a second definition would make the story ambiguous |
| no story of the plan has `API Operations` set to `Pending` | there is no design to build against yet |
| every operation a story names exists | the story cannot be built against a missing design |
| every operation in the contracts is used by a story | an operation nobody builds is a design that has drifted or was never planned |

**What an agent gets.** `kit contract <operationId>` prints the operation's id, method, path, file and summary, then its parameters, request body and responses as YAML. Local `$ref` values are replaced by what they point to, so the agent never has to follow a reference itself.

Example, with the design in `requirements/api/orders.yaml`:

```yaml
openapi: 3.1.0
info:
  title: Orders
  version: 1.0.0
paths:
  /orders/{id}/archive:
    post:
      operationId: archiveOrder
      summary: Archive a paid order
      parameters:
        - name: id
          in: path
          required: true
          schema: { type: integer }
      responses:
        "200":
          $ref: "#/components/responses/Order"
components:
  responses:
    Order:
      description: The archived order
      content:
        application/json:
          schema: { $ref: "#/components/schemas/Order" }
  schemas:
    Order:
      type: object
      required: [id, archived_at]
      properties:
        id: { type: integer }
        archived_at: { type: string, format: date-time }
```

```text
operation: archiveOrder
method: POST
path: /orders/{id}/archive
file: requirements/api/orders.yaml
summary: Archive a paid order
parameters: ...
responses:
  "200":
    description: The archived order
    content: ...schema with type object, required id and archived_at...
```

**Limit.** The kit checks structure, not the whole OpenAPI schema: it has no validator gem and adds none without a decision. A response that does not match the schema is caught by the request spec the RED step writes, not by the kit.

## 5. Data model in detail

**What the kit reads.** `*.sql`: each `CREATE TABLE` (with or without `IF NOT EXISTS`, quoted or not). The entity is the table name; the statement is shown as written. `*.schema.json`: the file's `title` names the collection; the schema is shown pretty-printed.

**Checks, in `kit stories`:** every entity a story names exists; a `.schema.json` with no title or that is not JSON is a problem; a name defined twice in the same form is a problem. An entity in a diagram and in a data dictionary is one entity, and `loans` finds the entity `Loan`.

**Not checked, on purpose:** a table with no story. Join tables and support tables are not any one story's; reporting them would fail every plan.

**What an agent gets.** `kit model <name>` prints the kind, the file, and the `CREATE TABLE` statement or the schema. A migration task gets the table exactly as designed; a model task gets its columns and types.

**SQL and NoSQL.** The Rails application is PostgreSQL. SQL is fully supported. A document schema is read and checked, so a design that uses one is not lost, but nothing builds a document store until the project chooses one (for example MongoDB, with its gem and its connection). That choice is a decision for the user, not the kit.

## 6. What the agents receive

The handoff (`.claude/orchestrator/contracts.md`) has two optional sections, which the gateway leaves out when a task does not need them:

| Section | Filled when | Filled from |
|---|---|---|
| `## Contract` | RED or GREEN of a task that touches a controller, a route or a request spec | `kit contract <id>` for each operation the story names |
| `## Data model` | RED or GREEN of a task that touches a migration or a model | `kit model <name>` for each entity the story names |

The agent then writes its request spec against the contract's status codes and body, and its migration against the table's columns. The request spec is the check that the implementation matches the design; the gate (`kit run red|green|done`) runs it like any other spec.

## 7. How it is verified

- The kit's tests: `ruby .claude/kit/test/orchestrator_test.rb` (71 runs) covers a story that names an existing operation, an operation no contract defines, a contract operation no story uses, a malformed contract, the `contract` command with `$ref` resolved, the sprint plan's own `API:` folder, a story naming an unknown entity, a document without a title, a duplicate table, and the `model` command.
- `ruby .claude/kit/test/kit_test.rb` (22 runs) covers the kit's home listing.
- Nothing here runs a live database or a live server. The design and the implementation meet only through the request spec and the migration.

## 8. Decisions taken, for review

| Decision | Chosen | Alternative, and why not |
|---|---|---|
| Where the design lives | the rails_ai_agents repository, under `requirements/` | read from the requirements repository directly: would make a build depend on a second checkout |
| Structure check | our own, read from YAML and JSON | a full OpenAPI validator: a new gem, not yet approved |
| Unused operations | a problem | a warning: a warning is ignored, and an unbuilt design stays |
| Unused tables | not a problem | a problem: join tables would fail every plan |
| Document schema | checked, not implemented | implemented: needs a store the stack does not have |

## 9. Commands

```bash
.claude/kit/kit stories requirements/sprints/sprint-12.md   # checks the plan and the contracts and the data model
.claude/kit/kit contract                                    # every operation
.claude/kit/kit contract archiveOrder                       # one operation, refs resolved
.claude/kit/kit model                                       # every entity
.claude/kit/kit model orders                                # one entity
```
