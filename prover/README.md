# underpin-prover

You have a method that makes a decision, and a second one that is meant to replace it. This gem answers one question:
does anybody get a different answer?

It runs both methods, unchanged, over every applicant that a schema allows. If they agree, that holds for all of them and
not for a sample. If they do not, it prints the smallest applicant that gets two answers, and the full set of those whose
answer changes. If it cannot tell, it refuses and says where.

```ruby
require "underpin/prover"

schema = Underpin::Schema.define do
  enum    :state, %i[CA FL TX]
  integer :revenue, 0..1_000_000_000, missing: true
  boolean :sprinklered, missing: true
  integer :years_owned, 0..200
  integer :years_in_business, 0..200
  valid { |f| f.years_owned <= f.years_in_business }
end

old = Underpin::Isolated.run(schema) { |facts| Legacy.decide(facts) }
new = Underpin::Isolated.run(schema) { |facts| service.decide(facts) }

result = Underpin::Compare.call(Underpin::Diagram.from(old), Underpin::Diagram.from(new))
result.equal?          # => false
result.witness.facts   # => { state: :CA, revenue: 5000001, sprinklered: false, ... }
puts result            # revenue: 5,000,001 to 5,000,999 => accept (fits) becomes refer (revenue)
result.reason_changes  # same outcome, other reason text: reported, does not make the two different
```

A method reads its facts as `facts.state`, `facts[:state]` or `facts.fetch(:state)`. Its answer is made of plain values.
For a hash with an `:outcome`, two answers are equal when `:outcome` and `:field` are equal.

## How it works

1. **Trace.** The method is run again and again. When it reads a state, a boolean or a value that may be missing, the run
   splits, and each side gets a real Ruby value. So `if`, `case`, a Hash and a Set behave as always. An integer is a
   stand-in: each comparison with it splits the run and returns a real `true` or `false`. No source is rewritten.
   Every path runs twice and must ask the same questions and give the same answer.
2. **Replay.** Ruby decides a few things about an object without asking it (`5.eql?(x)`). So each leaf of the tree is run
   on the real method with real integers: at both ends of every range, and at every integer written in the source files
   that ran.
3. **Diagram.** The tree becomes a decision diagram with one variable per field, whose domain is cut where the answer
   changes. For one order of fields there is only one such diagram: same root, same answers, and the reverse.
4. **Compare.** The two diagrams are walked together. A difference counts only if an applicant who meets the validity
   constraint can reach it. The smallest one is then run through both real methods before it is shown. "Smallest" means:
   the lowest value of the first field in the schema, then of the second, and so on; a missing value counts as the highest.

`Trace.run` does this in your process. `Isolated.run` does it in a forked process, where the clock, random numbers, `ENV`,
files, sockets, other processes, threads and common database drivers refuse while the method runs, and where Ruby's silent
operations on an integer refuse too. **Use `Isolated.run` for a proof that something depends on.** `Trace.run` is for
tests and for a page in the browser.

`Trace.run(schema, budget: 200_000, literals: [], sources: [])`: `literals` are more integers to replay, for example those
of a rulebook that is data; `sources` are more files to search for them, for example one that only holds constants.

## What it refuses

`Underpin::NotProvable` names the field, the operation and the line. It is an `Exception` and not a `StandardError`, and it
is remembered: neither `rescue => e` nor `rescue Exception` in the traced code can turn it into an answer.

| On an integer field | |
|---|---|
| works | `<` `<=` `>` `>=` `==` `!=` `<=>` with an integer on either side, `between?`, ranges, `case`, `to_i`, `nil?`, `+` and `-` with a constant, `*` and `/` by a positive constant, and any row of these |
| refuses | everything else: `%`, `abs`, `zero?`, `!`, floats, `to_s`, a Hash or Set lookup, `is_a?`, two fields compared or added, the integer inside the answer |

Also refused: a field that the schema does not declare, more paths than the budget, a method that asks or answers something
else the second time, a value kept from an earlier run, a hidden input (isolated only), a constraint that nobody meets.

To compare two fields, declare a derived field. Only the `valid` block may compare them, with `+` or `-` a constant.

## What it does not prove

- Only the declared schema. If the schema is wrong, or if the facts are derived wrongly before the method sees them, the
  proof is about other applicants. The derivation of ages and years from dates needs its own tests.
- Not that a rule is right, only that both sides decide the same.
- Not that the facts are fresh, that the service answers in time or that it runs this code. That is what `Bound` and the
  comparison of live traffic are for.
- `Trace.run` alone has a hole: a silent operation on a number that stands in no source file it knows. `Isolated.run` closes
  the ones we know of, by a list of guarded methods (`silent_operations.rb`, `hidden_inputs.rb`). A C extension can
  read a hidden input that is not on that list. A global variable or a constant is taken as it is during the trace.
- The `valid` block says who exists. If it leaves out a real applicant, nobody looks at that applicant.
- A method that raises a `StandardError` has the answer "raises", with the class. Both sides must then raise the same class.
- An endless loop in the traced method is an endless loop here. The budget counts paths, not steps.
- One trace at a time in one process.

Cost: a finite field splits a path once for each of its values, but only where it is read. Read the fields with many values
late, and declare fields in the order in which they are read. `bench/results.txt` has the numbers of an invented rulebook with six carriers.

## The bound

```ruby
Underpin::Bound.upper(mismatches: 0, requests: 4_741)   # => 0.0009999..., with alpha 0.05
```

An upper bound for the share of requests with a wrong answer, from a beta-binomial confidence sequence. It may be read
after every request; the usual bound is made for a single look and is wrong far more often when it is watched
(`test/bound_test.rb` computes both). The prior is Beta(1, 1000), chosen for a target of 0.1 %. Another one can be given,
but it has to be fixed before the first request. The 95 % hold if requests are independent and the rate is constant; real
traffic repeats and drifts. A new rulebook starts a new count.

## In the browser

`underpin/core` needs neither Prism nor JSON nor any other library. Without a file system, evaluate the files listed in
`core.rb` in that order, each under a name like `underpin/run.rb`, and the page's own code under another name: refusals name
the first line that is not in that folder. There is no Prism to find literals, so pass them as `literals:`.

## Tests

```
rake            # every test file, side by side
rake fuzz       # PAIRS=20000 PAIRS_SEED=2: more random rulebooks against brute force
rake broken     # breaks the prover in one place at a time; a test must notice each time
rake bench      # writes bench/results.txt
```

They need Ruby 4.0 or newer with the bundled gems Minitest and Rake.

## Credits

This is a combination of known ideas.

- Joseph P. Near and Daniel Jackson, [Symbolic Execution for (Almost) Free](https://dspace.mit.edu/handle/1721.1/86235) (2014) and
  [Rubicon](https://people.csail.mit.edu/jnear/rubicon/) (2012): symbolic values as a Ruby library inside the ordinary interpreter. The tracer
  descends from this. Their [Derailer](https://groups.csail.mit.edu/sdg/pubs/2014/derailer-ase14.pdf) (2014) states the limit that Ruby's conditionals cannot
  be redefined and rewrites the code; here the split happens in the comparison.
- Avik Chaudhuri and Jeffrey S. Foster, [Symbolic security analysis of Ruby-on-Rails web applications](https://doi.org/10.1145/1866307.1866373) (2010).
- A [Ruby gist](https://gist.github.com/LennaHammer/84be2238017c827b2b9dc5f52e41e88c) after "A Peer Architecture for Lightweight Symbolic Execution": the same loop of running again along a list of choices.
- [CrossHair](https://github.com/pschanely/CrossHair) for Python, whose `diffbehavior` looks for an input on which two functions differ.
- Fisler, Krishnamurthi, Meyerovich and Tschantz, [Margrave](https://cs.brown.edu/~kfisler/Pubs/icse05.pdf) (2005): the semantic difference between two versions of a
  policy with decision diagrams, and constraints for combinations that cannot occur. The comparison descends from this.
- Scott Hazelhurst, [Algorithms for Analysing Firewall and Router Access Lists](https://arxiv.org/abs/cs/0008006) (2000), and Alex X. Liu and Mohamed G. Gouda, Diverse Firewall
  Design (2008): the same question for lists of firewall rules.
- Karsten Strehl and Lothar Thiele (2000): interval decision diagrams.
- Calvanese and others, [Semantics and Analysis of DMN Decision Tables](https://arxiv.org/abs/1603.07466) (2016).
- [Scientist](https://github.com/github/scientist): running the old and the new code side by side in production.
- Howard, Ramdas, McAuliffe and Sekhon, [Time-uniform, nonparametric, nonasymptotic confidence sequences](https://arxiv.org/abs/1810.08240), for the bound, which goes back to Ville
  and Robbins.
