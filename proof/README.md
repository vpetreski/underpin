# The proof that unlocks the switch

```
ruby proof/certify.rb             # about half a minute; writes reports/certificate.json and reports/certificates/
ruby proof/test/certify_test.rb
```

Needs Ruby 4.1 and no gem. `certify.rb` runs the real legacy method and the real evaluator of the service over every applicant of the declared domain (`schema.rb`) and compares them.

1. **The move.** Legacy against rulebook v01. No applicant may get another answer: the mistakes of the old code move too, on purpose.
2. **Each repair.** v02 to v13 mend one mistake each. The certificate lists every applicant whose answer changes, as regions, and a summary by kind of change. The lever wants a person's signature for exactly that list.

A certificate names the files it speaks about by their hashes. Change one of them and it is worth nothing until this has run again.

What it does not say: that a rule is right, that the dates were turned into ages correctly (own tests), that the data is fresh or the service answers in time. See the limits in [the prover](../prover/README.md).
