# Active Agent Patterns

The templates these agents use are in [templates.md](templates.md).

## 1. Simple Generation

An action sets instance variables and calls `prompt`. Without a message, `prompt` renders the template named after the action.

```ruby
# app/agents/entity_summary_agent.rb
class EntitySummaryAgent < ApplicationAgent
  generate_with :anthropic, max_tokens: 500

  def summarize
    @entity = params[:entity]
    @submissions = @entity.submissions.order(created_at: :desc).limit(20)

    prompt
  end
end
```

```ruby
response = EntitySummaryAgent.with(entity: entity).summarize.generate_now
response.message.content     # the answer
response.usage.total_tokens  # what it cost
```

## 2. Structured Output

The `json_schema` name loads `classification.json` from the agent's views. The schema shapes the answer; it does not make it true or safe, so the service still validates it.

```ruby
# app/agents/submission_triage_agent.rb
class SubmissionTriageAgent < ApplicationAgent
  generate_with :anthropic, max_tokens: 300

  def classify
    @submission = params[:submission]

    prompt(response_format: { type: :json_schema, json_schema: :classification })
  end
end
```

The service calls the agent, checks the answer and saves it:

```ruby
# app/services/submissions/triage_service.rb
module Submissions
  class TriageService < ApplicationService
    CATEGORIES = %w[praise complaint question spam].freeze

    # Passing failures: left to the job, which tries again later
    RETRYABLE = [
      ActiveAgent::Providers::Errors::RateLimited,
      ActiveAgent::Providers::Errors::ServiceUnavailable
    ].freeze

    def initialize(submission:, agent: SubmissionTriageAgent)
      @submission = submission
      @agent = agent
    end

    def call
      response = @agent.with(submission: @submission).classify.generate_now
      return failure("No answer from the model") unless response.success? && response.message

      category = response.message.parsed_json&.dig(:category)
      return failure("Unexpected category") unless CATEGORIES.include?(category)

      @submission.update!(category: category)
      success(@submission)
    rescue *RETRYABLE
      raise
    rescue ActiveAgent::Providers::Errors::ProviderError => e
      Rails.logger.error("[#{self.class.name}] submission=#{@submission.id} #{e.class}")
      failure("The model could not be reached")
    end
  end
end
```

Provider errors, all under `ActiveAgent::Providers::Errors`:

| Error | Try again |
|---|---|
| `RateLimited`, `ServiceUnavailable` | Yes, with a wait |
| `ContextLengthExceeded` | Only with a shorter prompt |
| `AuthenticationFailed`, `InvalidRequest`, `ContentFiltered` | No |

## 3. Tools for a User

A tool is a public method of the agent, described to the model with a JSON Schema. `.as(user)` sets `current_user`, which the model cannot change.

```ruby
# app/agents/entity_support_agent.rb
class EntitySupportAgent < ApplicationAgent
  generate_with :anthropic, max_tokens: 800, max_tool_turns: 5

  FIND_ENTITIES = {
    name: "find_entities",
    description: "Finds the user's entities by name. Returns at most 10, with id, name and status.",
    parameters: {
      type: "object",
      properties: { name: { type: "string", description: "Part of the entity's name" } },
      required: ["name"]
    }
  }.freeze

  def answer
    prompt(params[:question], tools: [FIND_ENTITIES])
  end

  # Tool. Public, so the model can call it: reads through the policy scope only.
  def find_entities(name:)
    pattern = "%#{Entity.sanitize_sql_like(name)}%"
    entities = policy_scope(Entity).where(Entity.arel_table[:name].matches(pattern)).limit(10)

    { entities: entities.map { |entity| entity.slice(:id, :name, :status) } }
  end

  private

  def policy_scope(scope)
    raise ActiveAgent::NotAuthorized.new(action: action_name) unless current_user

    Pundit.policy_scope!(current_user, scope)
  end
end
```

```ruby
EntitySupportAgent.as(current_user).with(question: question).answer.generate_now
```

- A refusal inside a tool (`NotAuthorized`, or a class named in `denies_with`) goes back to the model as `{ error: ... }`. Any other exception ends the generation.
- Return small hashes with chosen fields, never a whole record.
- For plain reads over one model, `ActiveAgent::SchemaTools` in `app/agent_tools/` generates `find_`, `count_` and `get_` tools from an allowlist of columns, with `scope_by_policy`.

## 4. Background Generation

Default: a job that calls the service. The service keeps the validation, and the job keeps the retries.

```ruby
# app/jobs/triage_submission_job.rb
class TriageSubmissionJob < ApplicationJob
  queue_as :agents

  retry_on ActiveAgent::Providers::Errors::RateLimited,
           ActiveAgent::Providers::Errors::ServiceUnavailable,
           wait: :polynomially_longer, attempts: 5

  def perform(submission_id)
    submission = Submission.find_by(id: submission_id)
    return if submission.nil? || submission.category.present? # Idempotent: a repeat costs nothing

    Submissions::TriageService.call(submission: submission)
  end
end
```

Do not use `generate_later` for an answer you need: it queues `ActiveAgent::GenerationJob`, which throws the answer away, passes it to no callback, and does not retry an error. It fits only an agent whose tools do all the work.

The queue name `agents` must be in `config/queue.yml`, or a worker that reads `*`.

## 5. Streaming

Streaming needs `generate_now`. Run it in a job and broadcast each piece. `chunk.delta` can be `nil`.

```ruby
# app/agents/chat_agent.rb
class ChatAgent < ApplicationAgent
  generate_with :anthropic, max_tokens: 1000, stream: true

  on_stream :broadcast_delta
  on_stream_close :broadcast_done

  def reply
    prompt(params[:question])
  end

  private

  def broadcast_delta(chunk)
    return unless chunk.delta

    ActionCable.server.broadcast(stream_name, { type: "delta", text: chunk.delta })
  end

  def broadcast_done
    ActionCable.server.broadcast(stream_name, { type: "done" })
  end

  def stream_name = "chat_#{params[:chat_id]}"
end
```

The channel authorizes the subscription (see the `action-cable-patterns` skill). The client inserts the text with `textContent`, never `innerHTML`.

## 6. Delegation

One agent offers another as a tool. The called agent declares the contract; the caller sets the budget.

```ruby
# app/agents/tone_agent.rb
class ToneAgent < ApplicationAgent
  generate_with :anthropic, max_tokens: 100

  delegation :detect, description: "Detects the tone of a customer's message" do
    string :body, required: true, description: "The message, verbatim"

    returns do
      string :tone, required: true, enum: %w[calm upset angry], description: "The tone"
    end
  end

  def detect(body:)
    prompt(body)
  end
end
```

```ruby
# app/agents/reply_draft_agent.rb
class ReplyDraftAgent < ApplicationAgent
  generate_with :anthropic, max_tokens: 800

  delegation_budget max_calls: 3, max_duration: 30
  delegate_to ToneAgent, budget: { max_calls: 1, timeout: 10 }

  def draft
    prompt("Draft a reply to this message. Detect its tone first.\n\n#{params[:submission].content}")
  end
end
```

Use delegation only when the second task needs its own instructions or model. Otherwise one agent with one prompt is simpler and cheaper.

## Embeddings

`embed_with` sets the provider and model, and `embed` replaces `prompt`. Anthropic has no embeddings; use a provider that has them.

```ruby
vector = SearchAgent.embed(input: text).embed_now.data.first[:embedding]
```
