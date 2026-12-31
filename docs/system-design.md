# System design

## The problem

An agency fills in one application for a small business. Six insurance companies (carriers) are asked whether they want it, and those who do give a price. A person picks one and binds it: from then on there is cover.

All of that is one Rails application. One decision in it, **appetite**, is asked six times for every application, changes on the rhythm of the insurance companies and not of the software, and is what an AI agent wants to know first. It moves out. Three things make that dangerous:

1. **It is live.** There is no night without applications.
2. **Its mistakes are silent.** An agency that hears "no" goes elsewhere. No error, no ticket.
3. **Nobody knows all of its rules.** Some of what it does was never meant.

## The border

```
            agency, person                      AI agent
                  |                                 |
                  |                         +-------v-------+
                  |                         |    agents/    |  exchanges the person's token
                  |                         +-------+-------+
                  |                                 | v2
      +-----------v---------------------------------v---------------+
      |  monolith                                                   |
      |  web app, v1, v2: doors, no rules                           |
      |                                                             |
      |  access <-- intake <-- quoting <-- policies                 |
      |                          |  \                               |
      |                          |   +--> appetite (the old method)  |
      +--------------------------|-----------------------+----------+
                                 | facts, rulebook id    |
                       +---------v---------+      +------v-------+
                       |     appetite/     |      |  PostgreSQL  |
                       | rules are data    |      | a wall per   |
                       | no database       |      | agency       |
                       +-------------------+      +--------------+
```

The service gets 24 **facts** and the id of a **rulebook**, and gives an outcome. It has no database, no clock and no memory, and it asks nobody back. That is why this border was chosen: what crosses it is small and complete, and the same question always gets the
same answer. A price, by contrast, needs the carriers, takes seconds and is different tomorrow. It stays ([0002](adr/0002-appetite-is-the-border.md)).

Dates become ages on the side of the monolith, once, for both. So old and new always look at the same facts.

## The move

| State | Who answers | What happens beside it | To go on |
|---|---|---|---|
| `legacy` | the old method | nothing | the proof: no applicant gets another answer |
| `shadow` | the old method | a job asks the service later and compares | the proof, the bound at or below 0.1%, and the last 1,000 requests answered in time |
| `canary` | the service for one application in ten; where they disagree, the old method | both are compared | the same again |
| `service` | the service; the old method if it does not answer in time | both are compared, until the first repaired rule | |

The switch stands for one agency and one carrier. A step forward happens in one transaction: lock the switch, read the certificate and hash the files again, read the bound, move, write the audit. It stores **what was proved** next to the state, namely the rulebook and the
evaluator. An answer from anything else is a failed answer. So a new service answers nobody until the switch moves again. A change to the old method itself is a normal release of the monolith and takes effect at once; the next step is refused until it is proved again.

A step back asks for nothing. Applications without a price are decided again by the old method, and an answer that was still on its way is thrown away. A price that somebody already has in hand stays as it is.

## When the service is gone

A call has 0.2 seconds to connect, half a second to answer, 0.7 together, and no retry. After the first failure in a request the other carriers are not asked again. The old method answers, its answer is stored with the rulebook it stands for, and the switch cannot move forward until 1,000 requests in a row were answered in time. A dead service refuses at once, and nobody notices; a slow one costs the person half a second.
There is no circuit breaker, so a service that hangs for long costs that half second for each new application. That is the first thing to add if this were real.

While the service is gone, a carrier with a repaired rule gets the old, unrepaired answer. That is a choice: the answer from before the repair, instead of none.

## Money, people and agents

- **One bind.** Version 1, version 2 and the web app end in the same method. It wants a person with a live session, and a confirmation that the web app signed for exactly this price, cover, version and expiry. It checks the person's license for that state, the agency's contract with the carrier, and the premium up to which it may bind. Asked twice, it gives the
  same policy ([0006](adr/0006-one-bind-by-a-person.md)).
- **Agents** exchange the token of a person for a weaker one with both names in it (RFC 8693). The right to bind cannot be had there.
- **Agencies** are kept apart by the database, not by care in the code ([0005](adr/0005-the-database-keeps-tenants-apart.md)).
- **Work that must follow a change** goes through an outbox: a row in the same transaction. It may be delivered twice, never lost; every job is idempotent.

## What is not here

An event bus, a rules language of our own, a front-end framework, more than one region, real carriers. Each would be a system of its own and would show nothing about the move.

## Growing up

| When | Then |
|---|---|
| a rule needs two numbers of the applicant compared | declare the difference as a field of its own. The prover follows it |
| a carrier wants to change its rules every day | the certificates are already made per version; put them in a store instead of the repository |
| the proof takes minutes | trace each carrier alone. They share nothing |
| the old method is asked no more | delete it, and with it the comparison, the shadow and the switch. That is the point of all this |
