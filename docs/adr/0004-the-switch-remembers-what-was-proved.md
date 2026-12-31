# 0004 The switch remembers what was proved

**Status:** accepted, December 2026

## Context

The first design checked the proof at the moment of the step. The [TLA+ model](../../spec) of the switch found the hole before the code was finished: after the step, a new version of the service or of the rules changes answers, and no proof is asked for.

## Decision

A step stores the rulebook and the evaluator that were proved next to the state of the switch. Every request names the rulebook. Every answer names the evaluator, and an answer from another one counts as a failure. A new evaluator or new rules answer nobody until the switch moves again.

## What else was possible

**Check in the deployment pipeline.** Simpler, and good to have as well. But a pipeline can be bypassed, and it knows nothing of a service that somebody rolled back by hand.

## What it costs

A new version of the evaluator sends its carriers to the old method until it has its own proof and its own comparison. Each carrier goes back to `legacy` and climbs again, and carriers with repaired rules get the unrepaired ones for that time. The [runbook](../runbooks/the-move.md) has the steps. We accept that because the rules are data: a new rule is a new rulebook, not a new evaluator.
