# Prompt Previews

A preview shows the finished prompt (instructions, message, tools) without calling the model. Start the server and visit `/rails/agents`.

## Setup

Active Agent looks in `test/agents/previews`. Add the RSpec folder:

```ruby
# config/application.rb, inside the Application class
config.active_agent.preview_paths << Rails.root.join("spec/agents/previews").to_s
```

Previews are on in development only. Leave `config.active_agent.show_previews` alone in production: a preview shows the instructions and the data in them.

## Preview with Fake Data

Use unsaved objects, so that the preview needs no database rows.

```ruby
# spec/agents/previews/submission_triage_agent_preview.rb
class SubmissionTriageAgentPreview < ActiveAgent::Preview
  # Preview at: http://localhost:3000/rails/agents/submission_triage_agent/classify
  def classify
    submission = Submission.new(content: "The delivery was late and the box was open.", rating: 2)
    SubmissionTriageAgent.with(submission: submission).classify
  end

  # A long text, to see where it is cut
  def classify_long
    submission = Submission.new(content: "Late again. " * 1_000, rating: 1)
    SubmissionTriageAgent.with(submission: submission).classify
  end
end
```

## In the Console

```ruby
puts SubmissionTriageAgent.with(submission: Submission.last).classify.preview_prompt
```
