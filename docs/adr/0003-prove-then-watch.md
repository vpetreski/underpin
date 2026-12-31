# 0003 Prove, then watch

**Status:** accepted, December 2026

## Context

Before the switch moves we want to know that nobody is treated differently. There are three ways: tests, a comparison of live traffic, and a proof.

## Decision

A proof first, then the comparison. The proof covers every applicant of the declared domain. The comparison covers what a proof cannot see: time, networks, deployments, data.

The comparison uses a beta-binomial confidence sequence. An ordinary bound is made for one look, and people look all day; `prover/test/bound_test.rb` computes how often it is then wrong. 4,741 requests without a difference are enough for 0.1%.

A different answer and no answer are counted apart. A different answer stays in the count for good. A silence sets another counter back to zero, and the switch waits until 1,000 requests in a row were answered. When the service is silent the old method answers, so during the move nobody's answer changes.

## What else was possible

**Only live traffic,** as most teams do it. It is cheap, and we do it too. But rare applicants are rare there as well. A rule that is wrong for a revenue of exactly 5,000,000 may wait a year for its first victim, and that applicant will not complain.

**An SMT solver** such as Z3. Stronger, with arithmetic between fields. But somebody has to translate the Ruby method first, and then the proof is about the translation. Here the real method runs.

**A rules engine,** so that rules are data from the start. The new service does that. It does not help with the old method, which is the side that nobody understands.

## What it costs

- The rule must be a function: no clock, no database, no hidden input. Ours was written as one. In a real monolith, getting there is most of the work.
- The prover follows a part of Ruby and refuses the rest.
- A request without an answer is missing from the comparison, and it may not be like the others: a slow one is perhaps a difficult one.
- The 95% assumes independent requests and a constant rate. Real traffic has neither.
