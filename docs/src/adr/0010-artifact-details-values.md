# ADR 0010: The fixed values of artifact details

Status: Made by Claude; reversible; the owner can change it.

## Context

The specification asks for subtype, importance, language, editorial status
and bounded custom metadata, but does not list the values.

## Decision

Importance is `low`, `medium`, `high` or `essential`. Editorial status is
`raw`, `drafted`, `revised`, `polished` or `final`. Subtype is free text up
to 80 characters. Language is a BCP 47 tag. Metadata is a JSON object of at
most 4,096 bytes. Every field may be empty. A change is one
`ArtifactDetailsChanged` event and does not make a new revision of the
text.

## Consequences

Short closed lists make filters and counts useful; a free subtype avoids
guessing the author's words. New values are a code change; no schema
change is needed.

## Revisit when

The author's practice needs other values.
