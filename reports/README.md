# Where each number comes from

`results.json` has one key for each check. A key is written only by the command that measured it, together with that command and the time (UTC); every other key stays
as it was. So the keys can be from different days. `./underpin COMMAND` makes any of them again.

| Key | Command | What was done |
|---|---|---|
| `equal_before_switch` | `prove` | The legacy method and the real evaluator of the service with rulebook v01 were traced over the whole declared domain and compared. `paths` counts the ways through each. True only if every committed certificate says the same as the fresh one, date aside |
| `quirk_fixes_scoped` | `prove` | Twelve certificates, one for each later rulebook: together they list `regions` regions whose answers change, and form one chain from v01 to v13. Then 60,000 random applicants for each change: nobody outside what the reason of that rulebook names gets another answer |
| `tla_model`, `tla_broken_variants_fail` | `prove` | TLC over all models in [`spec/`](../spec/README.md). `states` is the sum of the generated states. Each broken variant has to fail for the stated reason |
| `planted_rules_caught` | `test` | Random mistakes planted in small rulebooks: every one that changes an answer for somebody was found, checked against brute force. And one dollar in the real rulebook |
| `lambda_emulator` | `test` | The service image, started as Lambda starts it, in AWS's runtime interface emulator: every rulebook, and one that does not exist. Not AWS itself |
| `tests` | `test` | Every fast suite and its seconds, all at the same time on one machine |
| `one_dollar_locks_the_switch` | `break` | One number in one rule changed by one, with a service of its own that runs it. The switch has to refuse before and after a new proof, and to move once the dollar is back |
| `shadow_bound` | `drill` or `shadow` | Real requests answered by the old method and compared with the service afterwards, for each carrier over both agencies. `requests`: those the service answered. `at_most`: more wrong answers than this share are excluded with 95% confidence, if requests are independent and the rate is constant. `answered_in_a_row`: answers since the last request that got none; a step needs 1,000 |
| `switch_locked_without_proof` | `drill` | Each time the switch had to refuse on the running system, and the reason it gave |
| `step_back`, `inflight_after_step_back` | `drill` | All twelve routes one step back at once. The clock starts before the first command and ends with the last decision that was made again, read from the time in its row |
| `bind_refused_for_agent` | `drill` | An agent with a valid token and a valid confirmation of its person tried to bind |
| `tenant_isolation` | `drill` | Requests for an application of the other agency, and every row of every table looked at in the database |
| `audit_chain` | `drill` | The chain of hashes computed again, and compared with heads that were noted outside the database during the run |
| `drill` | `drill` | The whole run, see below |
| `terraform_tests`, `helm_on_kind` | `infra` | See `infra/README.md` |

`certificate.json` and `certificates/` are described in [`proof/`](../proof/README.md), `spec/` in [`spec/`](../spec/README.md).

## The drill

`drill.json` has every step with the times of all requests before, during and after it.

- **Who asks.** Two agencies, `new_businesses_a_second` new businesses together. Each is a journey of three to seven requests over HTTP: take in the application, ask for quotes, look at them six seconds later; some then change the date,
  bind, bind twice at the same moment, or come through the old API. The businesses are invented, many of them close to a limit.
- **Open loop.** The moment of each request is fixed in advance. It does not wait for the answer to another business, and its time is counted from that moment. If the server stops for a second, everybody who was due in
  that second waits, and it shows. The program that sends runs on the same machine, beside the server, and takes its share of the processors.
- **What is a failure.** No answer in ten seconds, a broken connection, any status that is not the right one for this request, and any answer of a carrier that differs from what the rules say. The program works that answer out
  itself, with the legacy method or with the approved rulebook. Nothing is sent a second time. Expected refusals, such as the bind of an agent, are not failures; if one of them were allowed, that would be.
- **Before, during, after.** Ten seconds before a step; the step, at least five seconds; ten seconds after it. The faults last about 25 seconds.
- **Between the steps.** A failure is printed when it happens, and once a minute the times of everything since the last such line. `requests` and `failed` count the whole run. One failure anywhere fails the drill, and a step that was not made ends it, with `broken_off` and what was counted until then.
- **The faults are real processes.** The appetite container is killed. It is replaced by one that needs two seconds for each answer, then by one with another evaluator that is wrong at every limit.
- **A silence is not a wrong answer.** For each fault `drill.json` counts both: `different_answers`, and `silences` with their reason and how long the caller waited. After a silence the switch is locked
  until 1,000 requests in a row were answered (`locked_until_answers_came`). Silences outside the faults are listed too, beside the time that answered requests took. A connection has 0.2 seconds to open and the answer 0.5 to come.
- **The check afterwards** reads the database with SQL of its own. Then it damages the database once for each check, in a transaction that is undone, and each check has to see it.

The numbers are from one machine, named in `machine`, that was also doing other work. They show what a step costs compared with the seconds before it. They do not say how much traffic the system can take.
