# ADR 0011: An imported conversation is a source

Status: Made by Claude; reversible; the owner can change it.

## Context

Conversations must be imported with their messages, and contributions
must point back to the exact place they came from.

## Decision

A conversation is a source of type `conversation`, with a normal `SRC-`
number. Its messages are kept in order, with the original text and its
hash. A duplicate is the same messages in the same order, whatever the
format or title. Such sources are made only by importing, so each one has
its messages.

## Consequences

One kind of thing to cite, for the author and for agents. A better parser
can re-read the kept original later.

## Revisit when

Conversations need features that other sources should not have.
