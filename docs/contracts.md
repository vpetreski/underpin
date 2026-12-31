# Contracts

The parts of Underpin meet only here. A change to this page comes before the code that needs it.

## Words

- **Applicant**: a plain Ruby hash with the raw fields below. Money is whole dollars, dates are `Date`.
- **Facts**: the applicant after derivation: ages and years are whole numbers, dates are Julian day numbers (`Date#jd`), nothing else is computed later. A fact is read as `facts.revenue` or `facts[:revenue]`. The 24 facts and their
  ranges are `Appetite::Fields::DOMAIN` in the monolith and `Appetite::Inputs` in the service; a test holds the two equal.
- **Outcome**: `accept`, `refer`, `decline`, `not_offered`, `needs_answer`. `needs_answer` names one raw field (`founded_on`, not `years_in_business`), or `class_code`.
- **Answer**: `{ outcome:, field: nil or symbol, reason: symbol }`. Two answers are **equal** when `outcome` and `field` are equal. A different `reason` is reported and does not block.
- **Old method**, in the code `legacy`: the rule inside the monolith. **Service**, in the code `appetite`: the extracted one.
- **Agency**, in the code `tenant`: a customer of the platform, with its own people. **Carrier**: an insurance company.
- **Rulebook**: the rules of all carriers at one version, as canonical JSON. Its id is the SHA-256 of those bytes.

## Fields

| Field | Type | May be missing |
|---|---|---|
| `carrier` | one of the six carriers | no |
| `line` | `bop`, `gl`, `wc`, `auto` | no |
| `state` | ten states | no |
| `class_code` | text: NAICS edition and code (`2022-722511`), or `unknown` | no |
| `kind` | `new_business`, `renewal` | no |
| `quoted_on`, `effective_on` | date | no |
| `revenue`, `payroll` | integer, 0 to 1,000,000,000 | yes |
| `employees`, `power_units` | integer, 0 to 100,000 | yes |
| `founded_on`, `owned_since` | date | yes |
| `owner_trade_years` | integer, 0 to 80 | yes |
| `loss_count_3y`, `loss_total_3y` | integer | yes |
| `building_cover`, `sprinklered`, `has_prior_wc` | boolean | yes |
| `year_built`, `systems_updated_on` | integer year, date | yes |
| `coast_feet` | integer, 0 to 50,000,000 | yes |
| `online_pct`, `liquor_pct` | integer, 0 to 100 | yes |

Derived, by `Appetite::Facts.derive`: `years_in_business`, `years_owned`, `building_age`, `systems_age`, and the dates as day numbers.
Always true, declared as the validity constraint: `years_owned <= years_in_business`; `quoted_on <= effective_on`; `systems_age <= building_age`.

## The two implementations of appetite

```ruby
Appetite::Legacy.decide(facts)            # => Answer. The method inside the monolith. It is traced and never changed for the proof.
Appetite::Evaluator.new(rulebook).decide(facts)  # => Answer. The extracted service.
```

Neither reads the clock, the database, the environment or a global while it decides. `Appetite::Facts.derive` raises `Appetite::Facts::Invalid` for an applicant outside the domain; `.field` names the raw field.

## Prover (`prover/`, gem `underpin-prover`, standard library only)

```ruby
require "underpin/prover"                   # "underpin/core" in the browser: no Prism, so pass `literals:`
schema  = Underpin::Schema.define { enum :state, %i[CA FL]; integer :revenue, 0..1_000_000_000, missing: true; boolean :sprinklered, missing: true; valid { |f| ... } }
tree    = Underpin::Isolated.run(schema) { |facts| Appetite::Legacy.decide(facts) }   # a certificate uses this one; Trace.run is for tests and the browser
diagram = Underpin::Diagram.from(tree)
result  = Underpin::Compare.call(old_diagram, new_diagram)   # equal?, witness (.facts .old .new), regions, reason_changes
Underpin::Bound.upper(mismatches:, requests:, alpha: 0.05)   # valid while it is watched after every request
```

`Underpin::NotProvable` is an `Exception`, not a `StandardError`. It names the field, the operation and the line.

## The certificates (`proof/`)

`ruby proof/certify.rb` traces both sides over the whole declared domain and writes `reports/certificate.json` (the old method against v01) and `reports/certificates/<rulebook id>.json` (each later version against the one before it, named
in `before`): `{ equal, checked_at, prover, schema, legacy_source, evaluator_source, rulebook, before, summary, regions, reason_changes, witness, paths, leaves_replayed }`.

The five names `prover`, `schema`, `legacy_source`, `evaluator_source` and `rulebook` are SHA-256 values of the bytes they name; where a name stands for several files, of their bytes one after the other in the order of their paths. The list of
files is `Proof::FILES`. The switch computes them again. One different hash means no proof. A person who approves a change signs `before`, `rulebook`, `summary` and `regions` together: the summary is
what the person reads, the regions are what will happen.

If the first is not equal, there are no others, and older ones are removed. A later certificate runs the same evaluator on both sides, so it says nothing about what is wrong in the evaluator.

## Appetite service over HTTP

- `POST /v1/decisions` with `{ rulebook, facts }` answers `{ rulebook, outcome, field, reason, evaluator_source }`. An unknown rulebook id is `409`, never a guess. All 24 facts
  are sent, `null` for a missing one; anything else is `422`.
- `GET /healthz`: the process answers. `GET /readyz`: it can work. The monolith has both as well; it is ready without the appetite service, because then the old method answers.
- The same image answers a Lambda event with the same body.

## Switch

States per tenant and carrier: `legacy`, `shadow`, `canary`, `service`. One step at a time, forward only with a valid certificate and, from `shadow` on, a bound that holds. One step back is always allowed, without proof and without
the service. The check and the step are one transaction. `spec/` holds the model; the rules marked with * are there because the model broke an earlier version of this page.

- **What runs is what was proved.*** A step pins the rulebook id and the evaluator hash of its certificate to the route. A new rulebook or a new evaluator changes no answer until the switch moves again; an answer from another evaluator than
  the pinned one is a failed answer.
- **The first move changes no answer.** It goes to rulebook v01, which is what the old method does, and needs `equal: true`.
- **A later rulebook may change answers.*** From one version to the next, on a route in `service`: the certificate lists the regions whose answer changes, and a named person has approved the digest of exactly that list and its summary. Both are in the audit. The evaluator stays: if the certificate was made with another one than the route is pinned to, the answer is
  `another_evaluator`. Every step forward pins both anew, so a route gets a new evaluator that way and no other. The answers of an evaluator count only on routes that it is pinned to; so somebody has to go back to `legacy` and climb again before there are any.
  The traffic has to agree here too: with a bound that is too high the answer is `bound_too_high`, because on a later rulebook nothing is compared any more. A silence is no reason to refuse.
- **Who may.** Only a person with the role `operator`, signed in at that moment, moves the switch, in either direction. Only a person with the role `rules_approver` approves a changed list. Whoever moves the switch to a changed
  rulebook is not the one approver of its list: it takes two people. An agent has no role. A refusal is in the audit.
- **A step forward asks the service which evaluator it runs**, up to three times. Without an answer it is `service_silent`, not a wrong proof. A step back asks nothing.
- **What is stored** with an application is the answer and the rulebook id, not the route. An answer of the old method is stored with the id of v01.
- **After a step back**, everything that is still open is decided again by the old method: the current version of an application without a quote, that is not bound and whose policy can still start. An answer of the service that was still on its way is thrown away.* Issued quotes keep their answer.
  Whoever asks for quotes at that moment is told the answers that stand when the request ends. A step back has no time limit. With 1,000 open applications of an agency for that carrier it took 0.02 seconds, with 100,000 about one, with a million 29
  (measured once, PostgreSQL with two processors). Meanwhile requests of that agency for quotes wait; after 3 seconds they get a 503 and may be sent again.
  **Limit:** when the new answer is `accept` and the old one was not, nobody asks that carrier for a price by itself and nobody is told. It happens when somebody asks for quotes again. The proof says that the two answers are equal, so this can only be somebody whom a wrong service, or a later repair, had treated differently.
- **A changed `effective_on`** always means a new decision. A quote that was given for the old date is withdrawn.*
- **What the traffic has to say** before a step forward from `shadow` on. Two questions with two counts, both per carrier, rulebook and evaluator hash, over all tenants. A new evaluator starts at zero.*
  - *Are its answers right?* The bound above, over the requests that the service answered, is at most 0.1%. A different answer counts for ever; nobody can set this count back, or the bound would be worth nothing. Else `bound_too_high`.
  - *Does it answer?* It answered the last 1,000 requests in time. A timeout, an error or an answer from another evaluator or for another rulebook sets this count to 0. Else `too_silent`. When the service is silent the old method
    answers, so a silence changes nobody's answer and is no reason to lock the switch for good.
  - *Who counts?* No request does: it writes its own row in `comparisons`, so none waits for another. A job counts these rows every two seconds, in their order, and `switch:status` shows what is counted. A step forward first
    counts what is left, for all agencies. A row whose transaction ends late is counted when it is there. With the route locked, the step counts its own agency once more, so a difference in a request that was still under way
    there stops it. In another agency such a request can end between the count and the step, and then its difference stops the next step only.
  - The limit: a request without an answer is missing from the bound, and such requests may not be like the others.
- **A decision is never turned away because of the switch.** If the switch moved during each of three tries, the old method decides while the switch is held.
- **In the canary** one application in ten asks the service. Where both agree, the service's answer and reason count; where they do not, the old method's. In `service` the old method stands in when the service does not answer.

## Audit

- An entry is written in the transaction it tells about, without a lock and without a number: `audit_entries (id, payload)`. The payload is JSON with `at`, `action`, `sub`, `act`, `session`, `subject` and `data`.
- A job seals about every second, one at a time for each tenant: `audit_seals (seq, entry_id, previous, digest)`. `seq` counts from 1 without a gap. `digest` is the SHA-256 of `previous`, a line feed and the payload; the first `previous` is 64 zeros.
- The order of the chain is the order of sealing. An entry whose transaction took long stands after entries with a higher id.
- An entry without a seal is new. `unsealed_entries` is only the job's list of work; a check compares the two tables themselves.
- The application may add to both tables, and neither change nor delete.

## Settings

| Process | Needs |
|---|---|
| all of the monolith | `DATABASE_HOST`, `DATABASE_PORT`, `DATABASE_USER`, `DATABASE_PASSWORD`, `SECRET_KEY_BASE`, `APPETITE_URL` |
| its web process | also `TOKEN_SIGNING_KEY`, `AGENTS_URL` |
| migrations and `db:seed` | the user `underpin_owner`; every other process is `underpin_app`, which owns nothing. `db:seed` also `AGENT_SECRET` |
| the switch commands | `OPERATOR`, `OPERATOR_PASSWORD` |
| `agents/` | `AGENTS_URL` (the same value), `TOKEN_PUBLIC_KEY`, `AGENT_SECRET` |

## Events in the log

The alarms in `infra/terraform/modules/alarms` listen for three facts. The monolith writes each as one line of JSON on standard output, after the
transaction that made it true. A step comes through the outbox and may be written twice. Ids and words of the switch only, nothing about an applicant.

- `{ event: "appetite.compared", tenant, decision, carrier, rulebook, result }`: `equal`, `different` or `failed` (no valid answer in time), as in the table `comparisons`. Under a later rulebook nothing is compared; there only `failed` is written, and there is no row.
- `{ event: "switch.moved", tenant, carrier, from, to, direction, rulebook }`: `direction` is `forward` or `back`; a later rulebook is a step forward from `service` to `service`.
- `{ event: "switch.position", tenant, carrier, position, rulebook, proved }`: every minute, for every tenant and carrier. `proved` says whether the certificate for the pinned rulebook and evaluator still
  holds; it is `null` in `legacy`.

## Results

`reports/results.json`: one key per check, each `{ "pass": true, "command": "...", "at": "..." }`. `drill` also has `requests` and `failed`.

## Tokens and agents

Every token is signed by the monolith, has one audience and lives for minutes. None is worth anything after the session it came from has ended.

| Audience | Who holds it | How to get it | Can lead to a bind |
|---|---|---|---|
| `underpin:v1`, `underpin:v2` | the person's own programs | `POST /session/token` with `audience` | with a confirmation from the web app |
| the address of the agents' server (`AGENTS_URL`) | an agent, handed over by the person | `POST /session/token` with `audience=agents`, `agent`, and `scope` to give less than everything | never |
| `underpin:v2`, with `act` | the agents' server, for one call | `POST /oauth/token` (RFC 8693) with the token above as `subject_token` | never |

- A token names an agent (`may_act`) if, and only if, it is for the agents' server. Such a token opens no API. Only that agent can exchange it, with its own secret, for scopes that the person gave it and the agency allows it.
- An exchanged token cannot be exchanged again. No scope for a bind can be had through the exchange, and the bind refuses every token with `act`.
- `agents/` speaks MCP 2026-07-28 and calls API v2. It binds nothing: it returns the address of the page on which the person can.
- `GET /api/v2/applications/{id}/appetite` says what the six carriers think, without asking them for a price.
