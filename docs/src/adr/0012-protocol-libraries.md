# ADR 0012: Protocol libraries may use glue that does no I/O

Status: Made by Claude; reversible; the owner can change it.

## Context

A library in `libs/` was meant to use only the Glust stdlib. The MCP
protocol library has to read and write JSON, which comes from
`glue/glust_json`.

## Decision

`libs/` has two kinds of library. Domain libraries (`nabokov_core`) use
the stdlib only. Protocol libraries (`mcp_protocol`) may also use glue
packages that do no I/O, which today means only `glust_json`. They never
read files, sockets, input or the clock.

## Consequences

The rule's reason, no I/O by accident, still holds. No second JSON parser
is needed.

## Revisit when

A protocol library needs I/O; it would then move to the app or to `glue/`.
