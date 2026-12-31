# 0002 Appetite is the border

**Status:** accepted, December 2026

## Context

Something has to leave the monolith first. Candidates were appetite, prices, and the policies.

## Decision

Appetite. It is a function: facts and a rulebook in, an outcome out. It has no data of its own, so nothing has to be migrated and no transaction is cut in two. Turning dates into ages stays in the monolith, so that both sides look at the same facts.

## What else was possible

**A module inside the monolith, and no service.** Cheaper, and for one team it would be enough: the pack has a clean border today. The service earns its place only because its rules change on another rhythm than the application, and because others ask the same question.

**Prices first.** They are slower and would gain more from running apart. But they talk to carriers, wait for answers, and hold the state of a sale. A first extraction should be the one that can be undone.

## What it costs

A call over the network where a method call was: half a second at worst, one more thing to run, and a way to go on without it.
