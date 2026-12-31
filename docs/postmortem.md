# Three holes in our own lock

**What happened:** the lock on the lever was written down, reviewed and agreed. Then we built a model of it, and the model broke it twice. The load test broke it a third time. No real applicant was near it, so nobody was hurt.

## The first hole

The page said: *no step forward without a proof for exactly what runs.* Everybody read that as "what runs is proved". It is not the same. TLC, the program that tries every order of events in a model, needed nine steps:

> prove, check, step to `shadow`, the bound holds, check, step to `canary`, **publish a new rulebook**, ask, the answer arrives.

The last answer came from rules that nobody had compared with anything. The lock had guarded the step. It did not guard the days after it.

**Repair:** a step stores what was proved, and an answer from anything else is a failure ([0004](adr/0004-the-lever-remembers-what-was-proved.md)).

## The second hole

The proof had to say *equal*. But the whole plan is to move first and then repair twelve mistakes, and a repaired rule is not equal. With the first repair the lock would have closed for every agency and every carrier, for good. Sooner or later somebody would have built a way around it.

**Repair:** a second key. The proof lists whose answer changes, and a named person signs that list.

## Three smaller ones

- An answer could arrive after a step back and be stored as if nothing had happened. Now it is thrown away.
- A price could stay valid when the client moved the start of the policy. Now it is withdrawn.
- Comparisons made with one version of the service would have counted for the next. Now each starts at zero.

## A third hole, found by the load test

The lock also watches live traffic. The first rule said: no answer in time counts as a wrong answer. It sounded strict, and strict sounded safe.

Then the load test killed the service for a while and brought it back. In a trial run one company had 377 silences in its count. With that many, the bound needs about 450,000 clean requests to come back to 0.1 %. The lever for that company would have stayed locked all that time, although not one applicant had been given a wrong answer: the old method had answered each time.

The rule had put two questions into one number. *Is an answer different?* must never be forgotten. *Does the service answer?* is a question about today.

**Repair:** two counts. Differences stay for good, and nobody can reset them. A silence sets a second counter to zero, and the lever waits until the last 1,000 requests were all answered.

## Why a review did not find the first two

Each sentence of the page was right. The holes were between the sentences, in an order of events that nobody had thought of. People read a page from top to bottom. The model does not.

## What we changed in how we work

- A rule about "before" gets the question "and after?".
- Each property in the model has a variant with one guard removed, and that variant must fail. A model that cannot fail proves nothing.
- Each guard in the Ruby code has a test that takes it away and expects red (`BREAK=1 script/test`).

The model and its counterexamples are in [`spec/`](../spec).
