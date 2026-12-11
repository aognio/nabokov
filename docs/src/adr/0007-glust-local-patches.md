# ADR 0007: Keep Glust changes as local patches

Status: Decided for now; how they are merged is open.

## Context

Nabokov needs Glust fixes, and nothing is pushed to the owner's
repositories without his decision.

## Decision

Fixes are local commits on top of Glust commit `cc2d642`, exported with
`git format-patch` to `patches/glust/`. Every fix is general (not specific
to Nabokov) and has a regression test.

## Consequences

Building Nabokov needs a Glust with the patches applied (see
[Install and build](../guide/install.md)). The patch files are the record.

## Revisit when

The owner decides how the patches reach Glust.
