# US-005: Lend a Toy to a Family

| Field | Value |
|---|---|
| Story ID | US-005 |
| Type | Feature |
| Priority | Must |
| Story Points | 2 |
| Status | Draft |
| Dependencies | US-003, US-004 |
| Use Cases | UC-002 |
| API Operations | loans_create, toys_index |
| Data Entities | loans, toys, families |
| References | UC-002 steps 1-4, E1, E2; FR-003; RULE-002; RULE-004; NFR-002; builds loans_create; calls toys_index; [API contract](https://www.example.com/main/requirements/11-api-design/loans-apis-1.openapi.yaml); [data model](https://www.example.com/main/requirements/07-data-model/er-diagrams/lending.md) |

**As a** volunteer at the lending desk
**I want** to lend an available toy to a family
**So that** the family takes it home knowing when to bring it back

## Business Value

- Volunteers always know who has each toy and when it is due back.

## Scope

### In Scope

- The volunteer chooses a family and an available toy, and confirms the loan.
- The return date is shown as soon as the loan is confirmed.

### Out of Scope

- Loans longer than 14 days: US-009.
- Taking a toy back: US-006.

## Preconditions

- PRE-001: The toy is on the toy list (US-004).
- PRE-002: The family is registered.
- PRE-003: The loan period is set to 14 days (US-003).

## Business Rules

- BR-001: A family has at most 3 toys on loan at a time [RULE-002] (P-2, N-1)
- BR-002: A toy is due back 14 days after the day it is lent [RULE-004] (P-1)

## Acceptance Criteria

### Scenario P-1: An available toy is lent for 14 days
```gherkin
Given the Shah family has 1 toy on loan
And the toy "Wooden Train" is available
When the volunteer lends "Wooden Train" to the Shah family on 1 March 2027
Then the volunteer sees "Lent to the Shah family. Due back on 15 March 2027."
And the loan is saved and "Wooden Train" is marked as on loan
```

### Scenario P-2: A family borrows its third toy
```gherkin
Given the Shah family has 2 toys on loan
And the toy "Puzzle Box" is available
When the volunteer lends "Puzzle Box" to the Shah family on 1 March 2027
Then the volunteer sees "Lent to the Shah family. Due back on 15 March 2027."
And the Shah family has 3 toys on loan
```

### Scenario N-1: A family already has 3 toys
```gherkin
Given the Shah family has 3 toys on loan
And the toy "Building Blocks" is available
When the volunteer lends "Building Blocks" to the Shah family
Then the volunteer sees "This family already has 3 toys on loan."
And no loan is saved and "Building Blocks" stays available
```

### Scenario N-2: The toy was lent a moment ago
```gherkin
Given a volunteer has "Wooden Train" open to lend to the Shah family
And another volunteer has just lent it to the Rao family
When the first volunteer confirms the loan
Then the volunteer sees "This toy is already on loan."
And the loan to the Rao family stays unchanged
```

### Scenario N-3: A person without permission tries to lend a toy
```gherkin
Given a signed-in person does not have permission to lend toys
When the person tries to lend "Wooden Train" to the Shah family
Then the person sees "You do not have permission to lend toys."
And no loan is saved
```

## Edge Cases

- The family's third toy is accepted, the fourth is refused (P-2, N-1)
- Two volunteers lend the same toy at the same time: only the first loan is saved (N-2)

## Security Requirements

- Only people with permission to lend toys (PERMISSION-003) can do this; the server refuses everyone else (N-3)

## Non-Functional Requirements

- The confirmation appears within 2 seconds for 95% of loans [NFR-002]

## Definition of Done

- [ ] Every scenario has a passing test
- [ ] Every business rule is covered by a scenario
- [ ] Two loans of the same toy, confirmed at the same moment, leave exactly one loan
- [ ] Regression: US-004 scenarios still pass (both change whether a toy is available)

## Feedback

_No feedback recorded yet._
