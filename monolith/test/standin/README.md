A small stand-in for the prover's bound. `script/check` puts it in place only when `prover/` is not there. Tests that care about a bound do not rely on either: they
give `Quoting::Engines` their own, so they say the same with both.
