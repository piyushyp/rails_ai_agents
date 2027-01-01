---
paths:
  - "app/agents/**/*.rb"
  - "app/agent_tools/**/*.rb"
  - "app/views/agents/**/*"
  - "config/active_agent.yml"
  - "spec/agents/**/*.rb"
  - "spec/evals/**/*.rb"
---

# Active Agent Conventions

For agents of the `activeagent` gem in the application, not Claude Code agents in `.claude/agents/`.

- Agents stay thin, like controllers: collect data, call `prompt`. Services save the answer
- Prompts live in `app/views/agents/<name>/*.text.erb`, not in Ruby strings; `.md.erb` escapes HTML in the data
- No `instructions:` on `ApplicationAgent`: it overrides every agent's instructions template
- Every public method can be called by the model; helpers are `private`
- Pass the acting user with `.as(user)`; tools read through `policy_scope`
- User text is data: in the message, inside delimiters, never in the instructions
- Validate the model's answer before saving it; check `response.success?` before reading it
- Run slow calls in a job that calls the service; `generate_later` throws the answer away
- Set `max_tokens`, `max_tool_turns` and `timeout`; keep model names in `config/active_agent.yml`
- Specs never call a real model: stub the HTTP request, or assert on `preview_prompt`. Evals run only with `EVALS=1`
