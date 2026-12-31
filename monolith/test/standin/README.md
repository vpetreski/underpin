Small stand-ins for the two parts the monolith uses and does not own: `packs/appetite` and the prover's bound. `script/check` puts one in place only when the real part
is not there. Tests that care about an answer do not rely on either: they give `Quoting::Engines` their own rules, so they say the same with both.
