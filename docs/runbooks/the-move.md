# Runbook: moving the switch

For the person on duty who has never seen this. `./underpin` runs everything on one machine; in a cluster the same commands run in the monolith's pod as `bin/rails "switch:..."`.

Every step is made by a person with the role `operator`, who signs in with `OPERATOR` (the e-mail address) and `OPERATOR_PASSWORD` in the environment. Only the owner of the database can give that role.

## Something is wrong right now

Step back. It needs an operator, but no proof, no approval and not even the service.

```sh
bin/rails "switch:status[harbor]"                      # who answers for whom
bin/rails "switch:back[harbor,larkmoor,service]"       # the last word is the state you see
```

"The switch is at canary" means that somebody else was faster. Look again. One step back from `service` is `canary`; repeat it down to `legacy`. Applications without a price are decided again by themselves within seconds. Prices that people already have stay valid.

Then find the cause. Before you go forward again, run the proof.

## The normal move

1. `ruby proof/certify.rb`. It must say *equal for every applicant*. If not, it prints who differs. Stop there.
2. `switch:forward[AGENCY,CARRIER,legacy]`. The old method still answers everybody.
3. Wait until `switch:status` says that the bound holds: 4,741 comparisons without a difference, and the last 1,000 requests answered in time. All agencies count together.
4. `switch:forward[...,shadow]`, then after a look `switch:forward[...,canary]`.

## A repaired rule

1. Build the rulebook and the certificates. Both are reviewed like code.
2. A person with the role `rules_approver` opens `/rulebooks/ID`, reads whose answer changes, and approves. It cannot be the person who moves the switch, not even when somebody has both roles.
3. `switch:rulebook[AGENCY,CARRIER,FROM,TO]`.

## A new version of the service

A new evaluator has another hash, and nobody has proved it yet. From the moment it runs, its answers count as no answers and the old method decides, for every carrier. Nobody gets an answer that was not proved. But a carrier with repaired rules gets the unrepaired ones until you are through, so do this on a quiet day:

1. Prove first: `ruby proof/certify.rb` with the new version. Not equal means that it is not released.
2. Release it, with the new certificates.
3. Take each carrier back to `legacy`, then forward again. The comparison starts at zero for a new evaluator, so this takes 4,741 clean answers once more.
4. Bring back the repairs, one `switch:rulebook` after the other. The approvals still count, because the lists are the same. If a list changed, its approval is gone, and that is right.

This is the weakest part of the design. Changes of the evaluator are rare, because the rules are data and not code. If they were not rare, the next thing to build would be a proof of the new evaluator against the old one, and a step that needs only that.

## What the refusals mean

| It says | It means |
|---|---|
| `proof_missing ... evaluator_source_changed` | the running service is not the one that was proved |
| `service_silent` | the service was asked three times which evaluator it runs, and did not say. The last word is why: a `Timeout` or a refused connection means a dead, slow or very busy service, `answered 409` means that it does not have this rulebook. Look at the service, then try again. Stepping back does not need it |
| `proof_missing ... legacy_source_changed` | somebody touched the old method. Prove again |
| `bound_too_high` | too few comparisons, or a difference. It stops a repaired rule too. Look at the differences before you wait longer. Nobody can reset this count |
| `too_silent` | the service did not answer one of the last 1,000 requests in time. Repair it, then wait |
| `changes_not_approved` | nobody has signed whose answers change |
| `second_person_needed` | you signed the list yourself. Somebody else signs it, or somebody else moves the switch |
| `another_evaluator` | the list was made with another version of the service than the one this carrier was moved to. See "A new version of the service" |
| `role_missing` | you are signed in, but you are no operator |
| `try_again` | the database took too long, or somebody holds the switch. Nothing was moved. Look at the state, then repeat the command |
| `moved_meanwhile` | somebody else moved it, or its rulebook, since you looked |

## What to watch

The share of answers in which the old method stood in for the service; mismatches; the time of a call against its half second; applications without a decision after a step back, which must fall to zero.

## Handing it over

The next team can run this when somebody who did not build it has: made the move in a test system from this page alone; stepped back while requests were running; broken a rule and found the applicant; approved a repair as the second person; and explained why a new version of the service
does not answer anybody at first.
