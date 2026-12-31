# The monolith

A Rails app for agencies that sell insurance to small businesses: an application comes in, carriers say whether they want it, they give a price, a
person binds. Agencies, carriers and traffic are invented.

```sh
script/test                      # everything: tests, pack boundaries, style, Brakeman. Needs Docker only
script/test test/policies        # some of the tests
script/test smoke                # Puma, Solid Queue and the switch commands as real processes
BREAK=1 script/test              # takes each control away once and shows that a test notices
```

| Pack | What it is for | It may use |
|---|---|---|
| `access` | agencies, sessions, tokens, licenses; the wall between tenants; audit, outbox, idempotency keys | nothing |
| `intake` | applications and their versions | access, appetite |
| `quoting` | decisions, the switch between legacy code and service, the shadow, carriers, quotes | access, intake, appetite |
| `policies` | confirm, bind, issue | access, intake, quoting |
| `appetite` | the legacy rules | nothing |

What a pack shows to the others lies in its `app/public`. Packwerk refuses everything else. The controllers in `app/` are doors: they translate, and decide nothing.

## Rules that are easy to break

- **A tenant's rows are reached through `Access::Tenancy.within` only.** It opens a transaction and sets the tenant for that transaction. The application's
  database role owns nothing, and row-level security is forced. A query without a tenant finds no rows.
- **No transaction is open while the network is asked.** The appetite client refuses to run inside one.
- **There is one bind,** `Policies::Bind`. v1, v2 and the web app all call it. It wants a person with a live session, and a confirmation that the web app signed for
  this quote, premium, cover, version and expiry. A token with `act` never binds.
- **A person's token for an agent is for the agents' server** (`agents/`) and opens nothing here. The exchange turns it into one for v2. `docs/contracts.md` has the table.
- **Roles are given by the owner of the tables.** The application can read `users` and not write it.
- **Locks are taken in one order:** application, switch, decision, quote.
- **Nobody waits for the audit.** A request adds its entry and takes no lock. `Access::SealJob` gives the new entries their place in the chain, about every second. When every
  request made its own link, all writers of an agency stood in one line behind the disk, and a slow moment of it turned requests away.
- **`Access::Audit.verify` answers two questions:** does the chain hold (`intact`, `broken_at`), and does anything wait for its seal (`unsealed`, `oldest_unsealed` in seconds). A chain can be
  whole while the job stands still, so look at both. `bin/rails audit:verify` asks them for every agency, prints one line for each and ends with 1 if one is not in order.
- **A job may be lost, its work not.** The row says what is missing: a request that is `waiting` or a policy that is `bound` for 15 minutes goes through the outbox again. So every job
  has to bear running twice. An error of one agency does not stop the job for the others; it fails in the end.
- **Done events, idempotency keys and ended sessions go after 30 days** (`Access::ClearJob`). Applications, decisions, comparisons, quotes, policies and the audit stay.
- **A decision and a quote belong to a version of the application.** Every changed answer makes a new version; nothing has to be deleted.
- **The shadow is a mark on the decision row.** The user's request writes that row anyway. A job finds the mark and asks the service.
- **The comparison has workers of its own** (`config/queue.yml`). When the service hangs, they all wait for it; prices, policies and the outbox do not.
- **A step back touches only what is still open**, so its time does not grow with the years. A request that waits longer than three seconds
  for a row gets a 503 with `Retry-After` (in v1 the error `E503`), and nothing of it is stored.

## Log lines for the alarms

`appetite.compared`, `switch.moved` and, every minute, `switch.position` go to standard output as JSON, see the contract, "Events in the log". A step of
the switch goes through the outbox, so the jobs process writes it, also when somebody moved the switch from a console.

## Settings

`/healthz` says that the process answers, `/readyz` (and `/up`) that it reaches the database.

| Variable | Meaning |
|---|---|
| `DATABASE_HOST`, `DATABASE_PORT`, `DATABASE_USER`, `DATABASE_PASSWORD` | migrations run as `underpin_owner`, everything else as `underpin_app`; `db/roles.sql` makes both |
| `APPETITE_URL` | the extracted service |
| `TOKEN_SIGNING_KEY` | an EC key (P-256) in PEM, for the web process only; needed in production, made at start elsewhere |
| `AGENTS_URL` | the address of the agents' server, the audience of a token for an agent; the same value as there. `http://localhost:7580/mcp` without it |
| `AGENT_SECRET` | for `db:seed`: the secret of the agent `quoting-agent`; made up and printed without it |
| `OPERATOR`, `OPERATOR_PASSWORD` | for the switch commands: who moves it. The password is asked for at a terminal |
| `SECRET_KEY_BASE` | as in every Rails application |
| `ASSUME_SSL` | `0` for production mode without https, to try things at home |
| `PROOF_ROOT` | where the proof lies, see `config/proof.yml` |

`bin/rails "switch:status[harbor]"`, `"switch:forward[harbor,larkmoor,legacy]"` and `"switch:back[harbor,larkmoor,shadow]"` move the switch. The last word is the state you
saw: if somebody else moved it meanwhile, nothing happens. Moving needs a person with the role `operator`; looking needs nobody. `db:seed` opens each agency with Ana, who sells, Omar, who
is operator, and Rosa, who approves rules.

Once the service answers, `"switch:rulebook[harbor,larkmoor,FROM,TO]"` takes a carrier to another version of the rules. The certificate for that change lists whose answers
change. `ruby proof/certify.rb` writes it. A person with the role `rules_approver` reads a summary and the full list at `/rulebooks/TO` and approves it; without that, or when the same person moves the switch, it refuses. A step back from there leads to the old method's own rules.

## Limits

- The bound holds with 95% confidence if requests are independent and the rate is constant. It is about the requests that the service
  answered; those it did not answer are counted apart (`answered_in_a_row`), and they may not be like the others.
- The 1,000 answers in a row are in the order in which their comparisons were written, not in which they were asked. A silence that is
  counted late starts the row again, so the count can be too low for a while, never too high. After a
  silence the carriers that come after it in the same application are not asked. In `canary` a job asks for them later, so their counts notice
  as well. In `service` nobody asks for them again: the old method's answer stays, and their counts notice nothing. A step forward still needs a
  service that answers at that moment.
- The audit chain shows a changed or removed entry once it is sealed, about a second after it was written. Before that an entry is as safe as any other row. No schedule runs `audit:verify` yet. Somebody who owns the table can cut off its end; only a head that was noted elsewhere shows that.
- The carriers are functions in this process, with the manners of real ones. No network lies between.
