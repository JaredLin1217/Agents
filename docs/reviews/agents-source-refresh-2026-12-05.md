# Official source review, 2026-12-05

The [GPT-6.1 Sol model reference](https://developers.openai.com/api/docs/models/gpt-6.1-sol)
continues to document low, medium, high, xhigh and max reasoning, with medium
as the API default. Tool calling requires the Responses API. These API facts
do not configure a Codex host or establish a measured model-performance result.

The [latest family guide](https://developers.openai.com/api/docs/guides/latest-model)
now describes GPT-6.2. Its current migration instructions must not be presented
as a GPT-6.1-specific contract merely because an old query parameter names that
model. Consult the selected model's reference and evaluate the actual workload.
This review preserves the existing selected model and host settings.

The [hooks reference](https://learn.chatgpt.com/docs/hooks) documents structured
JSON event fields and permission/trust boundaries. The transcript format remains
an unstable interface; use documented hook fields rather than parsing transcript
internals.

The three Markdown sources were retrieved successfully, compared with these
boundaries and hashed. Their current hashes, checked date and 30-day review
deadlines are recorded in `docs/agents/sources.json`. Earlier source reviews
and immutable knowledge records remain available as historical evidence.
