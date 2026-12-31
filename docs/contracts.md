# Contracts

The parts of Underpin meet only here. A change to this page comes before the code that needs it.

## Words

- **Applicant**: a plain Ruby hash with the raw fields below. Money is whole dollars, dates are `Date`.
- **Facts**: the applicant after derivation: ages and years are whole numbers, dates are Julian day numbers (`Date#jd`), nothing else is computed later. A fact is read as `facts.revenue` or `facts[:revenue]`. The 24 facts and their
  ranges are `Appetite::Fields::DOMAIN` in the monolith and `Appetite::Inputs` in the service; a test holds the two equal.
- **Outcome**: `accept`, `refer`, `decline`, `not_offered`, `needs_answer`. `needs_answer` names one raw field (`founded_on`, not `years_in_business`), or `class_code`.
- **Answer**: `{ outcome:, field: nil or symbol, reason: symbol }`. Two answers are **equal** when `outcome` and `field` are equal. A different `reason` is reported and does not block.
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

Neither reads the clock, the database, the environment or a global while it decides.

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

`ruby proof/certify.rb` traces both sides over the whole declared domain and writes `reports/certificate.json` (the legacy code against v01) and `reports/certificates/<rulebook id>.json` (each later version against the one before it, named
in `before`): `{ equal, checked_at, prover, schema, legacy_source, evaluator_source, rulebook, before, summary, regions, reason_changes, witness, paths, leaves_replayed }`.

The five names `prover`, `schema`, `legacy_source`, `evaluator_source` and `rulebook` are SHA-256 values of the bytes they name; where a name stands for several files, of their bytes one after the other in the order of their paths. The list of
files is `Proof::FILES`. The switch computes them again. One different hash means no proof. `summary` is what a person reads before signing a change; the signature is for `regions`.

## Appetite service over HTTP

- `POST /v1/decisions` with `{ rulebook, facts }` answers `{ rulebook, outcome, field, reason, evaluator_source }`. An unknown rulebook id is `409`, never a guess. All 24 facts
  are sent, `null` for a missing one; anything else is `422`.
- `GET /healthz`, `GET /readyz`.
- The same image answers a Lambda event with the same body.

## Switch

States per tenant and carrier: `legacy`, `shadow`, `canary`, `service`. One step at a time, forward only with a valid certificate and, from `shadow` on, a bound that holds. One step back is always allowed, without proof and without
the service. The check and the step are one transaction. `spec/` holds the model; the rules marked with * are there because the model broke an earlier version of this page.

- **What runs is what was proved.*** A step pins the rulebook id and the evaluator hash of its certificate to the route. A new rulebook or a new evaluator changes no answer until the lever moves again; an answer from another evaluator than
  the pinned one is a failed answer.
- **The first move changes no answer.** It goes to rulebook v01, which is what the legacy code does, and needs `equal: true`.
- **A later rulebook may change answers.*** From one version to the next, on a route in `service`: the certificate lists the regions whose answer changes, and a named person has approved the digest of exactly that list. Both are in the audit.
- **What is stored** with an application is the answer and the rulebook id, not the route. An answer of the legacy code is stored with the id of v01.
- **After a step back**, applications without a quote are decided again by the legacy code. An answer of the service that was still on its way is thrown away.* Issued quotes keep their answer.
- **A changed `effective_on`** always means a new decision. A quote that was given for the old date is withdrawn.*
- **What the traffic has to say** before a step forward from `shadow` on. Two questions with two counts, both per carrier, rulebook and evaluator hash, over all tenants. A new evaluator starts at zero.*
  - *Are its answers right?* The bound above, over the requests that the service answered, is at most 0.1 %. A different answer counts for ever; nobody can set this count back, or the bound would be worth nothing. Else `bound_too_high`.
  - *Does it answer?* It answered the last 1,000 requests in time. A timeout, an error or an answer from another evaluator or for another rulebook sets this count to 0. Else `too_silent`. When the service is silent the legacy code
    answers, so a silence changes nobody's answer and is no reason to lock the switch for good.
  - The limit: a request without an answer is missing from the bound, and such requests may not be like the others.
- **A decision is never turned away because of the switch.** If the switch moved during each of three tries, the legacy code decides while the switch is held.
- **In the canary** the legacy answer wins a disagreement. In `service` the legacy code stands in when the service does not answer.

## Events in the log

The alarms in `infra/terraform/modules/alarms` listen for three facts. The monolith writes each as one line of JSON on standard output, after the
transaction that made it true. A step comes through the outbox and may be written twice. Ids and words of the switch only, nothing about an applicant.

- `{ event: "appetite.compared", tenant, decision, carrier, rulebook, result }`: `equal`, `different` or `failed` (no valid answer in time), as in the table `comparisons`.
- `{ event: "switch.moved", tenant, carrier, from, to, direction, rulebook }`: `direction` is `forward` or `back`; a later rulebook is a step forward from `service` to `service`.
- `{ event: "switch.position", tenant, carrier, position, rulebook, proved }`: every minute, for every tenant and carrier. `proved` says whether the certificate for the pinned rulebook and evaluator still
  holds; it is `null` in `legacy`.

## Results

`reports/results.json`: one key per check, each `{ "pass": true, "command": "...", "at": "..." }`. `drill` also has `requests` and `failed`.
