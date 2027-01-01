# The switch, as a model

`Switch.tla` describes the switch that moves a live decision from the old method to the service: per tenant and carrier, `legacy`, `shadow`, `canary`, `service`. TLC, the TLA+ model
checker, tries every order in which its steps can happen, within the bounds below. Tests cannot do that: the interesting moments lie between two transactions.

```
spec/check.sh                    # all 21 models, four at a time
spec/check.sh LateAnswerStored   # one model; prints its counterexample
spec/check.sh --container        # without Java on the machine
```

The script downloads TLC 1.7.4 once and checks its SHA-256. It fails unless the design holds **and** every broken variant is refuted for the stated reason. Each model leaves `reports/spec/NAME.json`,
and `NAME.txt` with the counterexample when there is one; `all.json` is the summary. It needs `bash`, `curl` and Java, or Docker.

## What is modeled

- **What runs**: a version of the code (legacy source, evaluator, schema and prover together) and a rulebook. `Deploy` and `Publish` change them at any moment.
- **The certificate**: the versions it names, and whether the answers were found equal. New code or a new rulebook makes it stale.
- **A change of the rules**: a list of whose answer changes, made with the code of that day on both sides; a person signs it; a route in `service` moves to that rulebook.
- **The bound**: per carrier it holds or it does not, and that can change at any moment.
- **The switch**: an operator checks, then acts. Two operators can do so at once. A step back asks for nothing and can come at any moment, also between a check and its act.
- **An application**: open, decided, quoted, bound. Its request to the service and the answer are two separate moments, so an answer can arrive after a step back, after a new date, or never.
- **The service** may die at any moment and stay dead.
- **A bind** comes from a person in an interactive session, or from an agent.

Every action is one database transaction. That is a demand on the code, not a fact about it; see "Where this lives in the code".

## What holds

| Property | In words | Fails in |
|---|---|---|
| `StepIsCertified` | No step forward without a certificate for exactly what runs and, from `shadow` on, a bound that holds | `CheckThenAct`, `HashesNotCompared` |
| `ChangeIsBacked` | No other rulebook on a route in `service` while the bound does not hold | `ChangeWithoutTraffic` |
| `OneStepAtATime` | One route moves, by one step | `CheckThenActTwoSteps` |
| `QuoteIsKept` | A quoted or bound application keeps its answer and its rulebook id until its own date changes | `RoutePinned` |
| `BackMeansBack` | After a step back, no application without a quote keeps an answer the service gave before it | `StepBackForgets`, `LateAnswerStored` |
| `DateIsAnswered` | The stored answer is the answer for the stored effective date | `NewDateOldAnswer` |
| `BoundOnce` | An application is bound at most once | `BindAgain` |
| `BoundByAPerson` | A bind never comes from an agent | `SessionNotChecked` |
| `BackIsOpen` | Outside `legacy`, a step back is possible in every state | `StepBackLockedToo` |
| `OnlySignedChanges` | An answer of the service differs from the old method's only by changes of the rules that a person signed | `EvaluatorNotCompared` |
| `EveryoneIsDecided` | Every application under way gets a decision | `NoFallback` |

`EveryoneIsDecided` is a promise about the future, so it needs an assumption. It is only this: the monolith keeps working, that is, it asks, it gives up on time and it decides, when it can. Nothing is
assumed about the service, the operators, the prover or the traffic. `BackIsOpen` needs no assumption at all.

## The runs

State counts are from a real run and are the same every time: each model has one worker. So are the steps to a failure, except for `NoFallback`: its promise is about the future, and TLC may find another run each time. "Distinct" counts states that differ by more than the names of tenants, carriers, applications and operators; `Liveness` and
`NoFallback` do not use that shortcut.

| Holds | Tenants × carriers | Applications | Operators | Code, rulebooks, dates | Steps forward | Generated | Distinct | Depth |
|---|---|---|---|---|---|---|---|---|
| `TwoOperators` | 1 × 1 | 1 | 2 | 2, 2, 2 | 4 | 2,537,169 | 391,332 | 30 |
| `TwoApplications` | 1 × 1 | 2 | 1 | 1, 2, 2 | 3 | 1,743,912 | 270,166 | 30 |
| `FourRoutes` | 2 × 2 | 1 | 2 | 1, 2, 1 | 3 | 1,570,760 | 236,008 | 23 |
| `ProofKept` | 1 × 1 | 1 | 1 | 3, 2, 2 | 4 | 3,444,497 | 500,528 | 34 |
| `Liveness` | 1 × 1 | 1 | 1 | 2, 2, 2 | 4 | 455,487 | 79,634 | 27 |

| Broken | The one change | TLC finds | Steps |
|---|---|---|---|
| `CheckThenAct` | The act trusts what the operator saw at the check | `StepIsCertified` is false | Prove, Check, Deploy, StepForward |
| `CheckThenActTwoSteps` | The same, asked about steps instead of certificates | `OneStepAtATime` is false | Prove, Check, StepForward, BoundHolds, Check, StepBack, StepForward |
| `HashesNotCompared` | The lock reads `equal` and does not compare the hashes | `StepIsCertified` is false | Prove, Deploy, Check, StepForward |
| `RoutePinned` | The route is stored, and the answer worked out again | `QuoteIsKept` is false | Prove, Check, StepForward, BoundHolds, Check, StepForward, Ask, Arrive, Quote, Publish |
| `StepBackForgets` | The step back moves only the switch | `BackMeansBack` is false | Prove, Check, StepForward, BoundHolds, Check, StepForward, Ask, Arrive, StepBack |
| `LateAnswerStored` | An answer is stored whenever it arrives | `BackMeansBack` is false | Prove, Check, StepForward, BoundHolds, Check, StepForward, Ask, StepBack, Arrive |
| `SessionNotChecked` | The bind does not ask who calls | `BoundByAPerson` is false | LegacyDecides, Quote, Bind |
| `BindAgain` | A repeated bind is carried out | `BoundOnce` is false | LegacyDecides, Quote, Bind, Bind |
| `NewDateOldAnswer` | A new date keeps the old answer | `DateIsAnswered` is false | LegacyDecides, ChangeDate |
| `StepBackLockedToo` | The step back needs a certificate | `BackIsOpen` is false | Prove, Check, StepForward, Deploy |
| `NoFallback` | The old method does not take over | `EveryoneIsDecided` is false | Prove, Check, StepForward, BoundHolds, Check, StepForward, Check, StepForward, Ask, Die |
| `EvaluatorNotCompared` | A change of the rules takes the code of its list, whichever the route was moved to | `OnlySignedChanges` is false | Prove, Check, StepForward, BoundHolds, Check, StepForward, Check, StepForward, Deploy, Publish, List, Sign, BoundHolds, ChangeRules, Ask, Arrive |
| `ChangeWithoutTraffic` | A change of the rules does not ask what the traffic says | `ChangeIsBacked` is false | Prove, Check, StepForward, BoundHolds, Check, StepForward, Check, StepForward, Publish, List, Sign, ChangeRules |
| `RulebookAfterTheSwitch` | None: the contract as written | `NobodysAnswerChanged` is false | Prove, Check, StepForward, BoundHolds, Check, StepForward, Publish, Ask, Arrive |

A model that cannot fail proves nothing, and neither does one in which nothing happens. So the script also demands that `ProofKept` takes every action, and two more models must reach a state worth reaching:

- `QuoteOutlivesTheService`: a quote from the service is bound after its route is back in `legacy`: Prove, Check, StepForward, BoundHolds, Check, StepForward, Ask, Arrive, Quote, StepBack, StepBack, Bind.
- `SecondClimb`: a route goes back and reaches `service` again: Prove, Check, StepForward, BoundHolds, Check, StepForward, Check, StepForward, StepBack, Check, StepForward.

## What the model says about the contract

The model follows `docs/contracts.md`, section "Switch". Where the page was silent, it had to choose; for points 4, 6 and 7 the page has a rule now.

1. **The lock guards the step, not what comes after it.** `RulebookAfterTheSwitch` is the contract as written, with no flaw added. The route is in `canary`, a rulebook that changes an answer is published, and the service gives
   that answer without a proof. New code does the same. `ProofKept` closes it: a step forward stores the proved versions next to the state, the service is asked for that rulebook, and an answer from any
   other code is not used. Then no answer changes but by a signed list (`OnlySignedChanges`).
2. **The first rulebook that changes an answer on purpose locks every route.** It can never get a certificate that says `equal`, and a rulebook holds the rules of all carriers. So from then on no tenant and no carrier can go
   forward (`AFixLocksEveryRoute`, checked in `TwoOperators`). So the contract has a second way: a signed list of the differences, on a route that is in `service` (`List`, `Sign`, `ChangeRules`).
3. **A database transaction does not hold back a deployment.** The model lets the act and its check happen in one moment. Between reading the hashes and the commit, new code can still start. The kept proof of point 1 covers this too.
4. **Answers on their way.** "Decided again" must include the answer that was asked for before the step back and arrives after it (`LateAnswerStored`). The contract did not say so at first; now such an answer is thrown away.
5. **A quote and a new date.** "Issued quotes keep their answer" and "a changed `effective_on` always means a new decision" meet when a quoted application changes its date. The model lets the date win: the quote is withdrawn.
   After the bind, the date no longer changes here.
6. **The rulebook id of a legacy answer.** The old method reads no rulebook. The model stores none; the contract now says that such an answer is stored with the id of v01.
7. **Old traffic and new code.** The contract did not say at first whether requests watched with an earlier evaluator still count; now a new evaluator starts at zero. Here a new version of the code or of the rulebook starts the bound again.

8. **A signed list is about the rules only.** It is made with one version of the code on both sides, so it cannot show what that code itself changes. If the step takes the code along, answers change that are on no list
   (`EvaluatorNotCompared`). This hole was found by reading the Ruby code, because the model had no such step then. So the route keeps the code it was moved to.

9. **A change of the rules is the last look at the traffic.** Afterwards nothing is compared any more, because the answers are meant to differ. An earlier version of `change_rulebook!` did not ask for the bound, and neither did this
   model; a review of the code found it. Now both do (`ChangeWithoutTraffic`). The model is stricter than the code: here a new rulebook starts the bound again, there the count belongs to the first rulebook and stays.

## Where this lives in the code

| Property | What the code has to do | Where |
|---|---|---|
| `StepIsCertified` | Read and hash the certificate again inside the transaction that moves the switch, with the row of the switch locked | `Quoting::Switch.forward!` and `change_rulebook!`, `Quoting::Certificate`, `Quoting::RuleChanges` |
| `ChangeIsBacked` | The bound over all answers of the evaluator that the route was moved to, compared with the old method, read with the row of the switch locked | `Quoting::Switch.change_rulebook!` |
| `OneStepAtATime` | The act names the state the operator saw; a row that moved meanwhile refuses it | `Quoting::Switch.forward!` and `back!`, argument `from:` |
| `QuoteIsKept` | A quote stores its own answer and rulebook id; nothing updates them | table `quotes` |
| `BackMeansBack` | The step back retires all decisions without a quote, in its own transaction. Every move raises a counter on the switch; an answer is stored only if the counter is still the one of the request | `Quoting::Switch.back!`, `Quoting::Decisions.ensure`, `Quoting::DecideAgainJob`; `Quoting::RecordCarrierAnswer` for a price on its way |
| `DateIsAnswered` | A decision belongs to one version of the application, and a new date is a new version | `Quoting::Decisions`, `Quoting::Quotes`, column `application_version` |
| `BoundOnce` | Lock the application, then look for a policy; a repeated bind returns the first one | `Policies::Bind` |
| `BoundByAPerson` | The check for a live session of a person sits in the one bind operation, not in the doors before it | `Policies::Bind` |
| `BackIsOpen` | The step back reads no certificate and no bound, and calls no service | `Quoting::Switch.back!` |
| `OnlySignedChanges` | The list names the evaluator it was made with; it has to be the one on the row of the switch | `Quoting::Switch.change_rulebook!` |
| `EveryoneIsDecided` | A time limit on every call; then the old method decides. No transaction is open during the call | `Quoting::Decisions`, `Quoting::AppetiteClient` |
| `NobodysAnswerChanged` | The kept proof: rulebook and evaluator stored on the row of the switch and compared with every answer | `Quoting::Switch`, `Quoting::AppetiteClient` |

The model checks the design. It does not read the Ruby code: that the two agree is the work of the tests next to that code.

In the model, `epoch` rises only with a step back. A counter that rises with every move is stricter and just as good: an answer that was on its way during a step forward is asked for once more.

## What is left out

- **Who signs.** The code wants two people, one for the list and one for the switch. Here a list is signed or it is not.
- **A second guard.** `proof/certify.rb` writes no list at all when the move is not equal. The model does without it, to show that the first guard is enough.
- **The prover's correctness.** `Prove` always tells the truth. Whether it does is the subject of `prover/`.
- **The statistics.** The bound is only true or false; the number of requests behind it is not here.
- **The answers themselves.** A version either gives the same answers as the old method or it does not. Outcomes, fields and reasons do not appear, and an application that is refused simply stays decided.
- **The share of the canary.** In `canary`, either side may get any application. That covers every share.
- **The carrier's time for a quote**, prices, expiry, licenses, the confirmation of a bind, and the hash chain of the audit.
- **A crash in the middle of a transaction**, which the database undoes, and a lost database.
- **More than the bounds.** Two of everything finds the faults of two that meet. It is not a proof for a hundred.
