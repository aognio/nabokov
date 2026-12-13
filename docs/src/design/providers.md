# AI providers

Status: partly built. The provider interface and an offline mock are built
(N11.1, FR-AI-001, FR-AI-002), and `summarize` runs with the mock. No real
provider exists yet: choosing one, and how its key is supplied (FR-AI-003,
FR-AI-004), is N11.2 and waits for the author.

## The interface

The interface lives in the core library, in `nabokov_core/provider`, and
does no I/O. A provider is plain data:

- its id, such as `mock`;
- its models, each with a price per million input and output tokens, in
  millionths of a dollar;
- its embedding models, if any;
- what it can do: structured output, tools, embeddings.

A request names a model and carries the messages (system, user, assistant,
tool result), the kind of output wanted (plain text, or data that matches a
JTD schema), the tools offered, and the most output tokens wanted. A reply
carries the model that answered, the content (text, data or tool calls),
the tokens used, the cost and why it stopped (finished, or the token limit).
A failure is one of: invalid request, unauthorized, rate limited, refused,
unavailable, a bad reply, or cancelled.

`provider.call(provider, complete, request, cancelled)` is the one way in:

1. `check` refuses a request the provider can't take: an unknown model,
   no messages, an output limit out of range, structured output or tools
   that the provider lacks, structured output together with tools, or two
   tools with one name.
2. It checks for a cancel before the call and again after it.
3. `check_reply` refuses a reply that names another model, spends more
   output tokens than asked, gives text where data was asked (or the
   reverse), or calls a tool that was not offered.

`worst_cost` estimates the most a request could cost before it is sent
(input at four bytes a token, plus the whole output limit). A run uses it to
stop before a call that would go past its budget.

## Why `complete` is passed in, not stored

The function that sends a request is passed to `call` as an argument rather
than kept in the provider record. Glust can't yet keep a function that
captures values in a record field, list or tuple (G0.80, an open question
for the Glust owner), so the record holds only data. This also keeps the
core free of I/O: the app chooses the function, and tests pass the mock's.

## The mock

`nabokov_core/mock` answers on this computer and the same request always
gets the same reply:

- With no rule, it answers `mock reply to: ` and the start of the last user
  message, or, for structured output, the plainest value of the schema.
- Tests can give it rules: the first rule whose text is in the last user
  message wins, and it may answer with content or with a failure.
- It cuts text at the output limit and says it stopped at the limit.
- Its embeddings count the words of a text (three letters or more) in 32
  hashed slots, so texts that share words point the same way. Search by
  meaning uses them offline; they are not meaning.

The program lists it with `nabokov models` as `mock/mock-small` and
`mock/mock-large`. It needs no key and sends nothing out.

### Scripted mock replies

The program's mock can read rules from a JSON file named by the
`NABOKOV_MOCK_RULES` environment variable. Each rule has an optional `when`
(text to look for in the last user message) and one of `text`, `data` (a
structured reply) or `fail` with a `message`. The checks and the contract
samples use this to make `extract` find candidates in a known conversation:

```json
[{"when": "Conversation", "data": {"candidates": [
  {"kind": "idea", "title": "Reading by candle", "message": 3,
   "quote": "The lamp fails and he reads by candle."}]}}]
```

A file that cannot be read or does not hold such rules makes the call fail
with the reason, so a run stops instead of guessing. The file is test data:
it never reaches a real provider.

## What the program does around a call

- A run that calls a model names it as `provider/model` and must have a
  token budget; see [runs that call a model](../nabokov/actions.md#runs-that-call-a-model).
- The autonomy check sees the provider and the tokens, so a policy can bound
  both for an agent.
- A provider that is not on this computer is not sent private material
  unless the author allowed agents to read it.
- What a model writes is kept as unverified, tagged `origin:model`, and
  linked to what it came from. It never becomes canon by itself.
- What `extract` finds is held as candidates for the author's review, each
  with an exact quote of its message; see
  [extraction into candidates](../nabokov/actions.md#extraction-into-candidates).
