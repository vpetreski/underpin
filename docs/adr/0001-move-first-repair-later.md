# 0001 Move first, repair later

**Status:** accepted, December 2026

## Context

The old rule has twelve mistakes. While it is rewritten, it is tempting to repair them on the way.

## Decision

The service first does exactly what the old method does, all twelve mistakes included. The move is allowed only when no applicant gets a different answer. Then each mistake is repaired in a rulebook version of its own, with the same switch. For that step the proof lists the applicants whose
answer changes, and a person who owns the rules signs exactly that list.

## What else was possible

**Repair and move at once, with a list of allowed differences.** Our first design. It saves a dozen small steps. But every difference then has two possible causes, and each allowed one is a place where a real mistake can hide. "Nothing changed" is a sentence that a machine can check. "Only
the right things changed" is not.

## What it costs

- We write mistakes into new code on purpose. A reader has to be told why, so each has a number and a reason in `appetite/rulebooks/history.json`.
- The people who own the rules wait longer for the repairs.
