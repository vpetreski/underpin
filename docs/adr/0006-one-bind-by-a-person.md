# 0006 One bind, by a person

**Status:** accepted, December 2026

## Context

To bind is to promise money. Three doors lead there: an old API, a new one and the web app. AI agents use one of them for people who have a licence. A program has none.

## Decision

There is one method that binds, and the rule lives in it. It wants a person with a live session, and a confirmation that the web app signed for that session, price, cover, version and expiry. A token that carries an agent never binds, and token exchange does not offer the right.

## What else was possible

**A check at each door.** Then the oldest door is the weakest, and it is the one that nobody looks at.

**Let the person grant the right to an agent, up to an amount.** People will ask for it. It can be added in this one place, with a limit and an entry in the audit. Today no confirmation would exist that somebody could show later.

## What it costs

Clients of version 1 need one step more than before: a person confirms in the web app first. That breaks what they knew, on purpose, and is the only thing in version 1 that does.
