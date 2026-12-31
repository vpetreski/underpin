# 0007 Version 2 beside version 1

**Status:** accepted, December 2026

## Context

Clients live on version 1: every answer is a 200, money is text with a dollar sign, dates are American. It cannot be repaired without breaking them.

## Decision

Both versions run side by side over the same packs. A door translates and decides nothing. Version 2 is described in OpenAPI, tests hold the description and the answers together, and every POST wants an `Idempotency-Key`. Version 1 is frozen by tests, down to its oddities, and says in its
headers when it ends (RFC 9745, RFC 8594).

## What else was possible

**A gateway that turns version 1 into version 2.** One more thing to run, and its translation would hold rules sooner or later.

## What it costs

Each change to a pack has to be thought through for two doors until the end of version 1.
