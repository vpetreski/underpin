# Four holes in our own lock

**What happened:** the lock on the switch was written down, reviewed and agreed. Then, before the code was finished, we built a TLA+ model of it, and the model broke it twice. The load test broke it a third time. A review of the code found the fourth hole. No real applicant was near it, so nobody was hurt.

## The first hole

The page said: *no step forward without a proof for exactly what runs.* Everybody read that as "what runs is proved". It is not the same. TLC, the program that tries every order of events in a model, needed nine steps:

> prove, check, step to `shadow`, the bound holds, check, step to `canary`, **publish a new rulebook**, ask, the answer arrives.

The last answer came from rules that nobody had compared with anything. The lock had guarded the step. It did not guard the days after it.

**Repair:** a step stores what was proved, and an answer from anything else is a failure ([0004](adr/0004-the-switch-remembers-what-was-proved.md)).

## The second hole

The proof had to say *equal*. But the whole plan is to move first and then repair twelve mistakes, and a repaired rule is not equal. With the first repair the lock would have closed for every agency and every carrier, for good. Sooner or later somebody would have built a way around it.

**Repair:** a second key. The proof lists whose answer changes, and a named person signs that list.

## Three smaller ones

- An answer could arrive after a step back and be stored as if nothing had happened. Now it is thrown away.
- A price could stay valid when the client moved the start of the policy. Now it is withdrawn.
- Comparisons made with one version of the service would have counted for the next. Now each starts at zero.

## A third hole, found by the load test

The lock also watches live traffic. The first rule said: no answer in time counts as a wrong answer. It sounded strict and safe.

Then the load test killed the service for a while and brought it back. In a trial run one company had 377 silences in its count. With that many, the bound needs about 450,000 clean requests to come back to 0.1%. The switch for that company would have stayed locked all that time, although not one applicant had been given a wrong answer: the old method had answered each time.

The rule had put two questions into one number. *Is an answer different?* must never be forgotten. *Does the service answer?* is a question about today.

**Repair:** two counts. Differences stay for good, and nobody can reset them. A silence sets a second counter to zero, and the switch waits until the last 1,000 requests were all answered.

## A fourth hole, found by reading the code

The page said: *a later rulebook may change answers, but only for the applicants on a list that a person has approved.* The switch checked the list, the signature and the hash of the service that was running. Every check was right, and this could still happen:

> A company is moved, with rules v01 and evaluator Y. Somebody deploys evaluator X, with one `>` turned into `>=`. The proof of the move now says *not equal*. The same run also writes the list for the repair from v01 to v02. A person reads it and signs. The switch goes to v02 **and to X**.

The list was true. It compared the two rulebooks, with X on both sides, so it showed the repair and nothing else. Whoever stands exactly at a limit gets another answer from X and is on no list. The step changed two things, and the person had signed for one.

The model could not find this. It had no action for a change of the rulebook, although its page named the method that does it.

**Repair:** the switch refuses a list that was made with another evaluator than the one the company was moved to. A new evaluator comes in only by going back to `legacy` and climbing again, with the proof of the move and with its own traffic. And when the move is not equal, no list for a later repair is written, and the old ones are removed. The model now has the action, and a variant without this check fails after 16 steps.

## Not a hole in the lock: everybody in one line

The first full drill on the finished version turned 14 requests away, all within about a second, after three seconds of waiting. The new service had nothing to do with it.

Every request of an agency added its line to the same audit chain. Each line carries the hash of the one before, so each request held a lock until its commit was on the disk, and the next one waited. Then the disk was slow for a moment. The six rows that count the comparisons had the same fault. Every test was green, because no test had made many people come at once.

**Repair:** a request writes only rows of its own. One worker puts the entries into the chain, another one counts, both a moment later, and a step forward first counts what is still uncounted. The price: for about a second an entry of the audit is as safe as any other row, and not safer ([threat model](threat-model.md)).

## Why a review of the page did not find the first two

Each sentence of the page was right. The holes were between the sentences, in an order of events that nobody had thought of.

## What we changed in how we work

- A rule about "before" gets the question "and after?".
- A rule about a change gets the question "what else changes when this changes?".
- Each property in the model has a variant with one guard removed, and that variant must fail. A model that cannot fail proves nothing.
- What every request must write is a line in which every request waits. We look for such rows before the load does.
- Guards in the Ruby code are taken away one by one, and a test must turn red (`BREAK=1 monolith/script/test` and `BREAK=1 agents/script/test`).

The model and its counterexamples are in [`spec/`](../spec).
