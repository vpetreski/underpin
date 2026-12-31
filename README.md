<div align="center">

# Underpin

**Move a live decision out of a Rails monolith, and keep the switch locked until it is proved that nobody gets a different answer.**

[Try the prover in your browser](https://underpin-rails.vercel.app) · [Read the article, with a film](https://vanja.io/underpin/) · [How it is designed](docs/system-design.md) · [Run it](#run-it)

</div>

In 1930 a telephone company in Indianapolis moved its eight-story building to the back of the plot and turned it by ninety degrees. The people inside kept working and the telephones kept ringing. This repository does that with a decision
inside a Rails app.

The Rails app sells insurance to small businesses. Its most important rule is **appetite**: does this insurance company want this kind of business at all? The rule grew for ten years inside the monolith. It has to become a service of its own, while
people use it all day. The usual tools for that are tests and a comparison of live traffic. Both look at samples. And the worst mistake here makes no noise: **a wrong "no".** Nobody complains about a quote they never saw.

So the old method and the new service are both run over *every* applicant that the rules can tell apart. Only then does the switch move.

| | |
|---|---:|
| Paths through the old Ruby method | 29,937 |
| Paths through the new service | 21,245 |
| Applicants of the declared domain with a different answer | **0** |
| Time for this proof and twelve more, on a laptop | 33 s |
| Requests during the whole move under load | {{REQUESTS}} |
| of them failed | {{FAILED}} |

`time ruby proof/certify.rb` prints the first four (it needs Ruby 4.1; `./underpin prove certificates` needs only Docker), `./underpin drill` the last two. [Where each number is from](reports/README.md).

**What is invented:** the six insurance companies, their rules, the agencies, all traffic, and the ten years: the old code is written to behave like code that grew that long. The class codes and state laws are real, [with sources](docs/insurance.md). The cloud part is written and tested, and was never applied to an account.

## Run it

You need Docker. No account and no key.

```sh
git clone https://github.com/vpetreski/underpin && cd underpin
./underpin up       # the monolith, the service, PostgreSQL, two agencies with people
./underpin break    # change a rule by one dollar and watch the switch lock
./underpin drill    # the whole move under load, with a dead service and a step back
./underpin test     # every fast suite
./underpin down     # removes all of it
```

## Five ideas

**1. Run the real method, not a description of it.** The [prover](prover) is a Ruby gem without dependencies. It calls the unchanged method again and again. A state or a class code is a real Ruby value, and the run splits when the method reads it.
A number is a stand-in that splits the run when it is compared. What comes out is the full tree of decisions. When the prover meets something that it cannot follow, it refuses and names the line. It is built never to guess.

**2. Compare everybody.** Both trees become decision diagrams, for which equal means the same diagram. When two answers differ, you get the smallest applicant who is treated differently, checked against both real methods:

```
payroll 750,000   accept   becomes   refer
```

That is one dollar in one limit.

**3. Move first, repair later.** The old rule has [twelve mistakes](docs/insurance.md#the-twelve-mistakes-in-the-old-code). The service repeats all twelve, so the move changes nothing. Afterwards each one is repaired alone. The same prover lists exactly whose answer
changes, and a person signs that list before the switch moves.

**4. A proof cannot see everything, so watch too.** It knows nothing about slow networks, stale data or a wrong deployment. Live answers are compared as well, with an error bound that holds however often you look. When the
service is silent the old method answers, and the switch waits until the last 1,000 requests were answered in time. And one step back is always possible, without a proof and without the service.

**5. An agent asks, a person decides.** An AI agent can work for a signed-in person: fill in the application, ask for quotes. Its token carries both names. It cannot bind (buy) a policy through any API: one method does that, and it needs a person.

## Where to look

| | |
|---|---|
| [`monolith/`](monolith) | Rails 8.1 and PostgreSQL. Five packs with enforced borders, an old API beside version 2, row-level security, a hash-chained audit log |
| [`appetite/`](appetite) | the extracted service. One image for Kubernetes and Lambda |
| [`prover/`](prover) | the gem: trace, compare, bound |
| [`proof/`](proof) | what is proved here, and the certificates that open the lock |
| [`spec/`](spec) | the switch as a TLA+ model, with fourteen broken variants that must fail |
| [`agents/`](agents) | the door for AI agents (MCP) |
| [`infra/`](infra) | Terraform for AWS, a Helm chart, policies, and the tests for them |
| [`site/`](site) | the demo: the same prover in your browser, with two of the six carriers |
| [`docs/`](docs) | [system design](docs/system-design.md), [decisions](docs/adr), [threat model](docs/threat-model.md), [runbook](docs/runbooks/the-move.md), [what went wrong](docs/postmortem.md) |

**In a hurry?** Read [`legacy.rb`](monolith/packs/appetite/app/public/appetite/legacy.rb), then [`switch.rb`](monolith/packs/quoting/app/public/quoting/switch.rb), then [`explorer.rb`](prover/lib/underpin/explorer.rb).

## What this does not prove

- That a rule is right. Only that old and new decide the same.
- Anything outside the declared domain. Whether dates become ages correctly is a matter for tests, and they are there.
- That the bound holds for real traffic. It assumes independent requests and a constant rate.
- That this works for every method. The prover follows comparisons of a field with a constant, sums and simple products. Two fields compared with each other need a declared field of their own. It refuses the rest.

None of the parts is new. The gem combines known ideas, and [names them](prover/README.md#credits).

## License

MIT
