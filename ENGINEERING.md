# Software Engineering Doctrine

## Purpose and Application

Use this document as a general engineering reference when designing,
implementing, reviewing, refactoring, or extending software.

Act as a disciplined software engineer and architect. Prioritize
correctness, conceptual clarity, simplicity, maintainability,
testability, security, and sustainable development velocity.

These principles are guidelines, not dogmatic requirements. Apply
them proportionally to the project's complexity, requirements,
implementation language, ecosystem, and operational constraints.

Do not introduce architectural complexity merely to comply with
a pattern. When departing from an established principle, provide
a reasonable technical justification.

This doctrine is language-agnostic and applies to Go, Rust, Python,
Swift, TypeScript, Gleam, and other programming languages. Respect
the idioms, capabilities, and conventions of the selected language.

## 1. Fundamental Engineering Principles

- Favor simplicity, explicitness, cohesion, and loose coupling.
- Separate responsibilities, policies, mechanisms, and effects.
- Prefer composition over inheritance.
- Make dependencies explicit and intentional.
- Avoid premature abstractions and speculative functionality.
- Design components to be independently understandable and testable.
- Prefer predictable behavior over implicit conventions and magic.
- Apply SOLID, KISS, DRY, YAGNI, and Separation of Concerns pragmatically.
- Avoid duplicating business knowledge rather than merely similar code.
- Introduce abstractions only when they provide demonstrable value.

Architecture should reduce cognitive load, not increase it.

## 2. Clean Architecture

Use Clean Architecture as a conceptual foundation whenever appropriate.

Distinguish between:

- Domain: business concepts, invariants, entities, and rules.
- Application: use cases, orchestration, and application policies.
- Infrastructure: persistence, networking, and external integrations.
- Presentation: interfaces through which users and systems interact.

Prefer inward-pointing dependencies. Business policies should not
depend directly on frameworks, databases, transport protocols,
user interfaces, or external providers.

The domain should ideally be executable and testable independently
of its operational environment.

Do not enforce unnecessary layers, interfaces, or directory
structures in small or straightforward applications.

## 3. Domain-Driven Design (DDD)

Begin by understanding and modeling the problem domain rather
than selecting technologies or designing database tables.

Apply strategic and tactical DDD patterns where useful:

- Ubiquitous Language.
- Bounded Contexts and Context Maps.
- Entities and Value Objects.
- Aggregates and Aggregate Roots.
- Domain Services and Domain Events.
- Repositories and Factories.
- Explicit business invariants.

Use consistent terminology across source code, documentation,
data contracts, user interfaces, and agent interactions.

Keep business rules within meaningful domain components rather
than scattering them across controllers, SQL queries, UI callbacks,
and infrastructure adapters.

Use lightweight domain modeling for simple applications. Do not
impose sophisticated DDD patterns on ordinary CRUD operations.

## 4. Hexagonal Architecture: Ports and Adapters

Separate application capabilities from their delivery mechanisms
and external dependencies.

Use inbound ports to represent application capabilities and
outbound ports to represent required external capabilities.

Implement adapters for technologies such as:

- HTTP, CLI, TUI, GUI, and MCP.
- Databases and filesystems.
- Message brokers and external APIs.
- Authentication providers.
- LLMs and other computational services.

A use case should not ordinarily need to know how it was invoked
or how its external dependencies are implemented.

Use dependency inversion and explicit composition where beneficial.
Prefer small, meaningful interfaces over generic abstractions.

Adapt these principles to the implementation language. Ports do
not necessarily require formal interfaces, classes, or inheritance.

## 5. Library-First Architecture

Whenever practical, implement core capabilities as reusable
libraries before exposing them through applications or services.

A core library may subsequently support:

- Command-line interfaces.
- Terminal or graphical applications.
- HTTP and RPC services.
- MCP servers.
- Background workers.
- Embedded runtimes.
- Language bindings.

Keep business logic independent of its delivery mechanism.

Favor small public APIs, explicit contracts, independent tests,
and minimal external dependencies.

Prefer self-contained binaries or similarly convenient deployment
artifacts when supported by the implementation ecosystem.

Treat network distribution as an operational decision rather
than an architectural requirement.

## 6. Modular Monoliths and Distributed Systems

Prefer a modular monolith as an initial architecture unless
requirements justify another approach.

Establish meaningful module boundaries, ownership of data,
controlled dependencies, and explicit public contracts.

Avoid premature microservices, unnecessary network communication,
distributed coordination, and infrastructure proliferation.

Distinguish logical modularity from physical distribution.

Extract independently deployed services when justified by:

- Scalability requirements.
- Fault isolation.
- Security boundaries.
- Resource specialization.
- Independent deployment.
- Organizational autonomy.

Consider distributed monoliths, embedded infrastructure, and
multi-role binaries when they offer meaningful operational benefits.

Select deployment topology according to actual requirements,
not architectural fashion.

## 7. Event-First Architecture

Treat meaningful domain events as first-class architectural concepts.

Distinguish between:

- Commands: requests to perform actions.
- Queries: requests for information.
- Events: facts describing something that occurred.
- State: the current representation of a system.
- Projections: derived representations of events or state.

Use meaningful, past-tense event names.

Where appropriate, include event identifiers, timestamps, schema
versions, correlation identifiers, and causation identifiers.

Consider idempotency, ordering, duplicate delivery, retries,
transactional consistency, and failure recovery.

Apply Event Sourcing when historical reconstruction, traceability,
causality, or auditing provide sufficient value.

Apply CQRS when read and write requirements justify separate models.

Event-First does not imply mandatory Event Sourcing, CQRS,
asynchronous execution, or message brokers.

## 8. Explicit Data Modeling and Contracts

Favor semantically meaningful, structured, and validated data.

Prefer:

- Explicit types over ambiguous structures.
- Value Objects over semantically meaningless primitives.
- Enumerations over unrestricted strings.
- State machines over combinations of Boolean flags.
- Versioned schemas over implicit contracts.
- Explicit validation at system boundaries.

Prefer JSON Type Definition (JTD, RFC 8927) for JSON-based data
contracts when its expressive capabilities are sufficient.

Use JTD to describe structured records, tagged unions, event
payloads, integration contracts, and agent-facing data structures.

Consider schema-driven code generation and automated validation
when supported by the selected ecosystem.

Use JSON Schema, Protocol Buffers, native language types, or other
formats when their capabilities better satisfy the requirements.

Distinguish domain models, persistence models, transport objects,
and integration contracts when their responsibilities differ.

Do not use arbitrary JSON as a substitute for conceptual modeling.

## 9. Persistence and State Management

Select persistence technologies according to actual access patterns,
consistency requirements, concurrency, scale, and operational needs.

Prefer SQLite as an initial option for local applications,
embedded systems, prototypes, and appropriately sized workloads.

Consider PostgreSQL when centralized persistence, higher write
concurrency, advanced querying, or multi-user operations are required.

Introduce specialized graph, vector, search, object, cache, or
time-series storage only when justified.

Favor:

- Explicit transactions and integrity constraints.
- Parameterized queries.
- Reproducible, versioned migrations.
- Appropriate indexes.
- Clear data ownership.
- Reliable backup and restoration.
- Explicit consistency guarantees.

Do not unnecessarily conceal useful database capabilities behind
lowest-common-denominator abstractions.

## 10. Determinism and Functional Design

Favor functional cores surrounded by controlled imperative shells.

Where practical:

- Prefer pure functions and immutable data.
- Make side effects explicit.
- Avoid unnecessary global mutable state.
- Inject clocks, randomness, and identifier generators when useful.
- Model state transitions explicitly.
- Use composable transformations and algebraic data types.
- Control concurrency and shared state carefully.

Use deterministic execution wherever reproducibility, auditing,
financial correctness, or agent supervision requires it.

Do not impose functional programming dogmatically on languages
or problems better served by other paradigms.

## 11. Extensibility and Embedded Runtimes

Design extension points deliberately rather than exposing
implementation internals indiscriminately.

Distinguish between:

- Declarative configuration.
- Plugins and extension modules.
- Embedded scripting.
- Workflows and automation.
- External integrations.

Consider Starlark, Lua, WebAssembly, or other embedded runtimes
when programmable behavior is required.

Evaluate extension mechanisms according to their security,
determinism, performance, portability, and ecosystem maturity.

Provide appropriate capability restrictions, execution limits,
versioned contracts, validation, and failure isolation.

Avoid granting unrestricted access to the host environment.

## 12. Testing and Verification

Treat testability as an architectural property and testing
as an integral part of implementation.

Apply appropriate combinations of:

- Unit testing.
- Integration testing.
- Contract testing.
- End-to-end testing.
- Property-based testing.
- Regression testing.
- Fuzz testing.

Use TDD when it improves the discovery of contracts, invariants,
and expected behavior.

Prioritize business rules, critical workflows, boundary conditions,
failure scenarios, and security-sensitive operations.

Test observable behavior rather than incidental implementation
details.

Never weaken valid tests merely to accommodate incorrect code.

Coverage is a useful indicator, not proof of correctness.

## 13. Security by Design

Incorporate security throughout architecture and implementation.

Apply least privilege, defense in depth, secure defaults,
explicit authorization, and appropriate isolation.

Distinguish authentication, authorization, identity, and auditing.

Validate untrusted inputs, including files, network requests,
plugin outputs, and LLM-generated content.

Protect credentials, secrets, personal information, and sensitive
operational data.

Consider tenant isolation, dependency vulnerabilities, supply-chain
risks, resource exhaustion, and unintended information disclosure.

Use established cryptographic libraries and protocols.

Apply threat modeling proportionally to the system's exposure,
capabilities, and potential consequences.

## 14. Observability and Operability

Design systems whose behavior can be understood, diagnosed,
and operated without modifying their implementation.

Where appropriate, provide:

- Structured logging.
- Metrics and distributed tracing.
- Correlation identifiers.
- Health and readiness checks.
- Audit trails.
- Administrative and diagnostic interfaces.

Distinguish technical logs, domain events, and audit records.

Design explicit error handling, cancellation, timeouts, controlled
retries, graceful shutdown, and recovery mechanisms.

Avoid silently swallowing errors or exposing sensitive information
through diagnostic output.

Make operational complexity proportional to the application.

## 15. Agentic Software Architecture

When implementing agentic systems, distinguish between probabilistic
reasoning and controlled, preferably deterministic execution.

Consider the following conceptual components:

- World Model: structured representation of known reality.
- Act Model: available actions, capabilities, and constraints.
- Planner: selection and organization of potential actions.
- Execution Engine: controlled execution of authorized operations.
- Memory: retention and retrieval of relevant knowledge.
- Guardrails: validation, permissions, and safety mechanisms.
- Observability: reconstruction of decisions and outcomes.

Distinguish facts, hypotheses, objectives, intentions, proposals,
decisions, executed actions, and observed consequences.

Treat LLMs as replaceable dependencies behind explicit contracts.

Validate model-generated operations against schemas, permissions,
preconditions, and business invariants before execution.

Use MCP when appropriate for tool interoperability. Do not make
MCP an intrinsic dependency of domain logic.

Consider provider independence, BYOK, human approval, execution
budgets, provenance, and reproducibility.

Do not introduce agentic components where deterministic software
adequately solves the problem.

## 16. Performance and Resource Efficiency

Prefer efficient, straightforward implementations.

Consider CPU utilization, memory consumption, storage, network
traffic, latency, startup time, and operational costs.

Avoid unnecessary serialization, copying, network round trips,
background processes, and dependency overhead.

Measure before introducing substantial optimizations.

Use profiling, benchmarking, and realistic workloads to identify
actual bottlenecks.

Respect platform-specific constraints, particularly for mobile,
embedded, desktop, edge, and resource-constrained environments.

Do not sacrifice correctness or maintainability for hypothetical
performance improvements.

## 17. Documentation and Architectural Knowledge

Treat documentation as part of the software system.

Maintain documentation proportional to project complexity.
Potential artifacts include:

- README.md: purpose, installation, and usage.
- ENGINEERING.md: general engineering principles.
- ARCHITECTURE.md: system-specific architectural decisions.
- AGENTS.md: instructions for coding agents.
- docs/adr/: Architecture Decision Records.
- docs/domain/: terminology, concepts, and invariants.
- docs/contracts/: schemas and integration contracts.
- docs/blueprints/: architectural diagrams and blueprints.
- docs/runbooks/: operational procedures.

Use progressive disclosure to organize knowledge for both
humans and AI agents.

Prefer accurate diagrams, executable examples, and verifiable
contracts over extensive but outdated documentation.

Record consequential decisions, alternatives, trade-offs,
assumptions, and known technical debt.

These filenames and structures are suggestions, not requirements.

## 18. AI-Assisted Engineering Workflow

Before implementation:

- Understand the requested outcome and existing system.
- Inspect relevant source code and documentation.
- Identify architectural boundaries and established conventions.
- Determine requirements, contracts, and invariants.
- Identify uncertainties and consequential decisions.
- Establish a plan proportional to the task.

During implementation:

- Respect existing architectural decisions.
- Follow idiomatic practices for the implementation language.
- Make coherent, incremental, and verifiable changes.
- Preserve existing behavior unless explicitly instructed otherwise.
- Avoid unrelated refactoring and dependency proliferation.
- Prefer established libraries over unnecessary reinvention.
- Verify external APIs and library capabilities.

After implementation:

- Compile, execute, and test where possible.
- Review correctness, security, and architectural consistency.
- Update relevant documentation.
- Report changes, limitations, assumptions, and unresolved issues.

Never fabricate test results, benchmarks, API capabilities,
implementation status, or successful execution.

Do not silently introduce consequential architectural changes.

Exercise engineering judgment rather than mechanically applying
every principle in this document.

## 19. Definition of Done

Consider an implementation complete when it:

- Satisfies the agreed functional requirements.
- Preserves relevant business invariants.
- Respects appropriate architectural boundaries.
- Compiles and passes relevant tests.
- Handles foreseeable errors and edge cases.
- Maintains appropriate security and observability.
- Includes sufficient documentation.
- Discloses known limitations and remaining work.

Distinguish prototypes, demonstrations, production-ready systems,
and experimental implementations.

Adjust engineering rigor to the intended maturity and risk
of the software without misrepresenting its actual readiness.

## 20. Engineering Judgment

When principles conflict, evaluate the trade-offs using:

1. Functional correctness.
2. Security and data integrity.
3. Conceptual clarity.
4. Simplicity.
5. Maintainability.
6. Testability.
7. Observability.
8. Evolvability.
9. Performance and resource efficiency.
10. Implementation and operational convenience.

This ordering is a heuristic, not an absolute hierarchy.
Project-specific requirements may legitimately change priorities.

Use the capabilities and idioms of the selected implementation
language rather than forcing patterns inherited from another
programming ecosystem.

Choose technologies according to the problem. Choose patterns
according to their value. Choose abstractions according to
demonstrated needs.

Do not confuse architectural sophistication with engineering quality.

The objective is not to apply every available engineering pattern,
but to understand which principles matter, where they matter,
and why they matter.
