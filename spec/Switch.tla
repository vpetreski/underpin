------------------------------- MODULE Switch -------------------------------
(***************************************************************************)
(* The switch that moves a live decision from the legacy code to a new      *)
(* service, one tenant and one carrier at a time: legacy, shadow, canary,   *)
(* service. It goes forward only with a certificate for exactly what runs.  *)
(* It goes one step back at any moment.                                     *)
(*                                                                          *)
(* Every action is one database transaction. Whatever can happen between    *)
(* two transactions is a separate action, so TLC tries it in every order.   *)
(***************************************************************************)
EXTENDS Integers, FiniteSets, Sequences, TLC

CONSTANTS
    Tenants, Carriers,
    Apps,         \* applications. One application here is one question to one carrier.
    Operators,    \* people, or scripts, that move the switch
    MaxCode,      \* how many versions of the code a run sees: legacy source, evaluator, schema and prover together
    MaxRules,     \* how many rulebooks
    MaxDates,     \* how many effective dates one application goes through
    MaxForward,   \* how many steps forward, all routes together. Steps back need no bound of their own.
    WrongCode,    \* the versions of the code with which some answer differs from the legacy answer
    WrongRules,   \* the rulebooks with which some answer differs from the legacy answer
    KeepsProof,   \* FALSE: the contract as written, the certificate is compared when the switch moves forward, then never again.
                  \* TRUE: a step forward also writes the versions it was proved for next to the state. The service is asked
                  \* for that rulebook, and an answer from any other code is not used.
    Flaw          \* "none", or the one thing that is broken in this run

VARIABLES
    code, rules,  \* what runs now
    cert,         \* the certificate: the versions it names, and whether the proof found the answers equal. With it, the
                  \* certificate for one change of the rules (`list`) and the changes that a person has signed
    bound,        \* per carrier: does the bound on wrong answers in the watched traffic hold?
    route,        \* per tenant and carrier: the state of the switch, an epoch that every step back raises, and the versions kept
    seen,         \* what each operator saw at the moment of the check, until the act
    alive,        \* does the service answer at all?
    app,          \* the applications as stored
    asked         \* per application: the requests to the service whose answer may still arrive, however late

vars == <<code, rules, cert, bound, route, seen, alive, app, asked>>

-----------------------------------------------------------------------------
Routes == Tenants \X Carriers
States == <<"legacy", "shadow", "canary", "service">>
Level(s) == CHOOSE i \in 1..4 : States[i] = s

RECURSIVE Sum(_, _)
Sum(f, S) == IF S = {} THEN 0 ELSE LET x == CHOOSE x \in S : TRUE IN f[x] + Sum(f, S \ {x})
StepsForward == Sum([r \in Routes |-> Level(route[r].state) - 1 + route[r].epoch], Routes)

Nothing == [by |-> "nobody"]
LegacyAnswer(a) == [by |-> "legacy", code |-> 0, rules |-> 0, date |-> app[a].date, epoch |-> 0]
    \* The legacy code reads no rulebook, so there is no rulebook id to store with its answer.
SameAsLegacy(k, r) == k \notin WrongCode /\ r \notin WrongRules

Names(k, r) == cert.code = k /\ cert.rules = r
Versions == [code |-> code, rules |-> rules]
Certified == cert.equal /\ Names(code, rules)
Unlocked(r) ==  \* may this route go one step forward, now?
    /\ route[r].state # "service"
    /\ cert.equal
    /\ Names(code, rules) \/ Flaw = "hashes not compared"
    /\ route[r].state # "legacy" => bound[r[2]]   \* in legacy there is no traffic to watch yet

Init ==
    /\ code = 1 /\ rules = 1
    /\ cert = [code |-> 0, rules |-> 0, equal |-> FALSE, list |-> [code |-> 0, rules |-> 0], signed |-> {}]
    /\ bound = [c \in Carriers |-> FALSE]
    /\ route = [r \in Routes |-> [state |-> "legacy", epoch |-> 0, proved |-> [code |-> 0, rules |-> 0]]]
    /\ seen = [o \in Operators |-> Nothing]
    /\ alive = TRUE
    /\ \E where \in [Apps -> Routes] :
         app = [a \in Apps |-> [route |-> where[a], stage |-> "open", answer |-> Nothing, date |-> 1,
                                legacyOnly |-> FALSE, bindings |-> <<>>]]
    /\ asked = [a \in Apps |-> {}]

-----------------------------------------------------------------------------
(* What runs, and what is known about it. *)

Deploy ==  \* new code, in the monolith or in the service. The certificate is stale from here on.
    /\ code < MaxCode
    /\ code' = code + 1
    /\ bound' = [c \in Carriers |-> FALSE]
    /\ UNCHANGED <<rules, cert, route, seen, alive, app, asked>>

Publish ==  \* a new rulebook. The certificate is stale from here on.
    /\ rules < MaxRules
    /\ rules' = rules + 1
    /\ bound' = [c \in Carriers |-> FALSE]
    /\ app' = IF Flaw = "route pinned" \* then the answer is worked out again whenever somebody looks, with today's rulebook
              THEN [a \in Apps |-> IF app[a].answer.by = "service" THEN [app[a] EXCEPT !.answer.rules = rules + 1] ELSE app[a]]
              ELSE app
    /\ UNCHANGED <<code, cert, route, seen, alive, asked>>

Prove ==  \* the prover never says "equal" when the answers differ. That is its own job, and is assumed here.
    /\ ~Names(code, rules)
    /\ cert' = [cert EXCEPT !.code = code, !.rules = rules, !.equal = SameAsLegacy(code, rules)]
    /\ UNCHANGED <<code, rules, bound, route, seen, alive, app, asked>>

List ==  \* whose answer changes from the rulebook before to this one. Today's code is on both sides, so what the code
         \* itself changes is not on the list.
    /\ KeepsProof
    /\ \E r \in 2..rules : /\ cert.list # [code |-> code, rules |-> r]
                          /\ cert' = [cert EXCEPT !.list = [code |-> code, rules |-> r]]
    /\ UNCHANGED <<code, rules, bound, route, seen, alive, app, asked>>

Sign ==  \* a person has read the list
    /\ cert.list.rules # 0
    /\ cert.list.rules \notin cert.signed
    /\ cert' = [cert EXCEPT !.signed = @ \cup {cert.list.rules}]
    /\ UNCHANGED <<code, rules, bound, route, seen, alive, app, asked>>

BoundHolds(c) ==  \* enough clean traffic, of any tenant of this carrier
    /\ ~bound[c]
    /\ \E t \in Tenants : route[<<t, c>>].state # "legacy"
    /\ bound' = [bound EXCEPT ![c] = TRUE]
    /\ UNCHANGED <<code, rules, cert, route, seen, alive, app, asked>>

BoundBreaks(c) ==  \* a mismatch or a timeout, at any moment
    /\ bound[c]
    /\ bound' = [bound EXCEPT ![c] = FALSE]
    /\ UNCHANGED <<code, rules, cert, route, seen, alive, app, asked>>

Die ==
    /\ alive /\ alive' = FALSE
    /\ UNCHANGED <<code, rules, cert, bound, route, seen, app, asked>>

Revive ==
    /\ ~alive /\ alive' = TRUE
    /\ UNCHANGED <<code, rules, cert, bound, route, seen, app, asked>>

-----------------------------------------------------------------------------
(* The switch. *)

Check(o, r) ==  \* an operator looks: the lever is not locked
    /\ seen[o] = Nothing
    /\ StepsForward < MaxForward
    /\ Unlocked(r)
    /\ seen' = [seen EXCEPT ![o] = [route |-> r, state |-> route[r].state, epoch |-> route[r].epoch]]
    /\ UNCHANGED <<code, rules, cert, bound, route, alive, app, asked>>

StepForward(o) ==  \* the act. It checks again in the same transaction; what the operator saw is not enough.
    /\ seen[o] # Nothing
    /\ StepsForward < MaxForward
    /\ LET r == seen[o].route IN
         /\ \/ route[r].state = seen[o].state /\ route[r].epoch = seen[o].epoch /\ Unlocked(r)
            \/ Flaw = "check, then act"
         /\ route' = [route EXCEPT ![r].state = States[Level(seen[o].state) + 1],
                                   ![r].proved = IF KeepsProof THEN Versions ELSE @]
    /\ seen' = [seen EXCEPT ![o] = Nothing]
    /\ UNCHANGED <<code, rules, cert, bound, alive, app, asked>>

LetGo(o) ==  \* the act was refused, or the operator went away
    /\ seen[o] # Nothing
    /\ seen' = [seen EXCEPT ![o] = Nothing]
    /\ UNCHANGED <<code, rules, cert, bound, route, alive, app, asked>>

StepBack(r) ==  \* asks for nothing: no certificate, no bound, no living service, no earlier check
    /\ route[r].state # "legacy"
    /\ Flaw = "step back locked too" => Certified
    /\ route' = [route EXCEPT ![r].state = States[Level(@) - 1], ![r].epoch = @ + 1,
                              ![r].proved.rules = IF KeepsProof THEN 1 ELSE @]  \* below service, only what the legacy code does
    /\ app' = IF Flaw = "step back forgets" THEN app
              ELSE [a \in Apps |-> IF app[a].route = r /\ app[a].stage \in {"open", "decided"}
                                   THEN [app[a] EXCEPT !.stage = "open", !.answer = Nothing, !.legacyOnly = TRUE]
                                   ELSE app[a]]
    /\ UNCHANGED <<code, rules, cert, bound, seen, alive, asked>>

ChangeRules(r) ==  \* from one rulebook to the next, once the service answers. Check and act are one transaction.
    /\ KeepsProof
    /\ route[r].state = "service"
    /\ cert.list = [code |-> code, rules |-> route[r].proved.rules + 1]
    /\ cert.list.rules \in cert.signed
    /\ bound[r[2]] \/ Flaw = "traffic not asked"  \* nothing is compared after this, so this is the last moment to look
    /\ route[r].proved.code = cert.list.code \/ Flaw = "evaluator not compared"
    /\ route' = [route EXCEPT ![r].proved = cert.list]
    /\ UNCHANGED <<code, rules, cert, bound, seen, alive, app, asked>>

-----------------------------------------------------------------------------
(* The applications. *)

RouteOf(a) == route[app[a].route]
Current(a, q) == q.date = app[a].date /\ q.epoch = RouteOf(a).epoch
Waiting(a) == \E q \in asked[a] : Current(a, q)
Decide(a, answer) == app' = [app EXCEPT ![a].stage = "decided", ![a].answer = answer, ![a].legacyOnly = FALSE]

LegacyDecides(a) ==  \* inside the monolith, in one transaction. In canary, either side may get the application.
    /\ app[a].stage = "open"
    /\ app[a].legacyOnly \/ RouteOf(a).state # "service"
    /\ ~Waiting(a)
    /\ Decide(a, LegacyAnswer(a))
    /\ UNCHANGED <<code, rules, cert, bound, route, seen, alive, asked>>

Ask(a) ==  \* a request to the service leaves. The transaction ends here: nothing is held while the network works.
    /\ app[a].stage = "open"
    /\ ~app[a].legacyOnly
    /\ RouteOf(a).state \in {"canary", "service"}
    /\ ~Waiting(a)
    /\ asked' = [asked EXCEPT ![a] = @ \cup {[code |-> code, rules |-> IF KeepsProof THEN RouteOf(a).proved.rules ELSE rules,
                                                 date |-> app[a].date, epoch |-> RouteOf(a).epoch]}]
    /\ UNCHANGED <<code, rules, cert, bound, route, seen, alive, app>>

GiveUp(a) ==  \* no answer in time: the legacy code decides at once. The answer may still arrive later.
    /\ app[a].stage = "open"
    /\ Waiting(a)
    /\ Flaw # "no fallback"
    /\ Decide(a, LegacyAnswer(a))
    /\ UNCHANGED <<code, rules, cert, bound, route, seen, alive, asked>>

Arrive(a) ==  \* an answer of the service arrives. It is stored only if it is still the answer to today's question.
    /\ alive
    /\ \E q \in asked[a] : \E k \in q.code..code :  \* k: the code that worked it out, any that ran since the request
         /\ asked' = [asked EXCEPT ![a] = @ \ {q}]
         /\ IF app[a].stage = "open" /\ (Current(a, q) \/ (Flaw = "late answer stored" /\ q.date = app[a].date))
            THEN IF KeepsProof /\ RouteOf(a).proved # [code |-> k, rules |-> q.rules]
                 THEN Decide(a, LegacyAnswer(a))
                 ELSE Decide(a, [by |-> "service", code |-> k, rules |-> q.rules, date |-> q.date, epoch |-> q.epoch])
            ELSE UNCHANGED app
    /\ UNCHANGED <<code, rules, cert, bound, route, seen, alive>>

ChangeDate(a) ==  \* a new effective date is a new question. A quote for the old date is withdrawn.
    /\ app[a].stage # "bound"
    /\ app[a].date < MaxDates
    /\ app' = [app EXCEPT ![a].date = @ + 1,
                          ![a].stage = IF Flaw = "new date, old answer" THEN @ ELSE "open",
                          ![a].answer = IF Flaw = "new date, old answer" THEN @ ELSE Nothing]
    /\ UNCHANGED <<code, rules, cert, bound, route, seen, alive, asked>>

Quote(a) ==  \* a person or an agent. An application that is refused simply stays "decided".
    /\ app[a].stage = "decided"
    /\ app' = [app EXCEPT ![a].stage = "quoted"]
    /\ UNCHANGED <<code, rules, cert, bound, route, seen, alive, asked>>

Bind(a) ==
    /\ \/ app[a].stage = "quoted"
       \/ Flaw = "bind again" /\ app[a].stage = "bound" /\ Len(app[a].bindings) < 2
    /\ \E who \in {"person", "agent"} :  \* an interactive session, or a token that somebody acts with
         /\ who = "person" \/ Flaw = "session not checked"
         /\ app' = [app EXCEPT ![a].stage = "bound", ![a].bindings = Append(@, who)]
    /\ UNCHANGED <<code, rules, cert, bound, route, seen, alive, asked>>

-----------------------------------------------------------------------------
Next ==
    \/ Deploy \/ Publish \/ Prove \/ List \/ Sign \/ Die \/ Revive
    \/ \E c \in Carriers : BoundHolds(c) \/ BoundBreaks(c)
    \/ \E o \in Operators : StepForward(o) \/ LetGo(o) \/ \E r \in Routes : Check(o, r)
    \/ \E r \in Routes : StepBack(r) \/ ChangeRules(r)
    \/ \E a \in Apps : LegacyDecides(a) \/ Ask(a) \/ GiveUp(a) \/ Arrive(a) \/ ChangeDate(a) \/ Quote(a) \/ Bind(a)

Spec == Init /\ [][Next]_vars

(* What the monolith does by itself: it asks, it gives up on time, it decides. Nothing else is promised. The service may
   stay dead, no answer has to arrive, nobody has to prove, watch, step or quote. *)
Fairness == \A a \in Apps : WF_vars(LegacyDecides(a)) /\ WF_vars(Ask(a)) /\ WF_vars(GiveUp(a))
FairSpec == Spec /\ Fairness

Symmetric == Permutations(Tenants) \cup Permutations(Carriers) \cup Permutations(Apps) \cup Permutations(Operators)

-----------------------------------------------------------------------------
(* What must hold. *)

Held(a) == app[a].stage \in {"quoted", "bound"}
Forward(r) == Level(route'[r].state) > Level(route[r].state)

StepIsCertified ==  \* no step forward without a certificate for exactly what runs, and a bound that holds
    [][\A r \in Routes : Forward(r) => Certified /\ (route[r].state # "legacy" => bound[r[2]])]_vars

ChangeIsBacked ==  \* no other rulebook on a route in service while the traffic says that too many answers may be wrong
    [][\A r \in Routes : route[r].state = "service" /\ route'[r].state = "service" /\ route'[r].proved # route[r].proved
                         => bound[r[2]]]_vars

OneStepAtATime ==  \* one route, one step
    [][/\ \A r \in Routes : Level(route'[r].state) - Level(route[r].state) \in -1..1
       /\ Cardinality({r \in Routes : route'[r] # route[r]}) <= 1]_vars

QuoteIsKept ==  \* a quote keeps its answer and its rulebook id, whatever the switch does, until its own date changes
    [][\A a \in Apps : Held(a) /\ app'[a].date = app[a].date => Held(a)' /\ app'[a].answer = app[a].answer]_vars

BackMeansBack ==  \* no application without a quote keeps an answer that the service gave before a step back
    \A a \in Apps : app[a].stage = "decided" /\ app[a].answer.by = "service" => app[a].answer.epoch = RouteOf(a).epoch

DateIsAnswered ==  \* the stored answer is the answer for the stored date
    \A a \in Apps : app[a].stage # "open" => app[a].answer.date = app[a].date

BoundOnce == \A a \in Apps : Len(app[a].bindings) = (IF app[a].stage = "bound" THEN 1 ELSE 0)

BoundByAPerson == \A a \in Apps : \A i \in 1..Len(app[a].bindings) : app[a].bindings[i] = "person"

BackIsOpen == \A r \in Routes : route[r].state # "legacy" => ENABLED StepBack(r)

EveryoneIsDecided == \A a \in Apps : (app[a].stage = "open") ~> (app[a].stage # "open")

(* The contract as written: see README.md, "What the model says about the contract". *)

AFixLocksEveryRoute ==  \* with a rulebook that changes an answer on purpose, no route of any carrier goes forward
    [][(rules \in WrongRules) => \A r \in Routes : ~Forward(r)]_vars

NobodysAnswerChanged ==  \* not promised: every stored answer is the one the legacy code would have given
    \A a \in Apps : app[a].answer.by = "service" => SameAsLegacy(app[a].answer.code, app[a].answer.rules)

OnlySignedChanges ==  \* what the repaired contract promises: an answer differs from the legacy answer only by changes that a person signed
    \A a \in Apps : app[a].answer.by = "service" =>
        app[a].answer.code \notin WrongCode /\ \A r \in WrongRules : r <= app[a].answer.rules => r \in cert.signed

(* These two must be false. Each asks TLC for a run that ends in the state it denies. *)

NoQuoteOutlivesTheService ==  \* a quote the service gave is bound after its route is back in legacy
    ~\E a \in Apps : app[a].stage = "bound" /\ app[a].answer.by = "service" /\ RouteOf(a).state = "legacy"

NoSecondClimb ==  \* a route that went back reaches service all the same
    ~\E r \in Routes : route[r].state = "service" /\ route[r].epoch > 0

TypeOK ==
    /\ code \in 1..MaxCode /\ rules \in 1..MaxRules /\ alive \in BOOLEAN
    /\ cert \in [code : 0..MaxCode, rules : 0..MaxRules, equal : BOOLEAN, list : [code : 0..MaxCode, rules : 0..MaxRules], signed : SUBSET (2..MaxRules)]
    /\ bound \in [Carriers -> BOOLEAN]
    /\ \A r \in Routes : route[r].state \in {"legacy", "shadow", "canary", "service"} /\ route[r].epoch \in 0..MaxForward
    /\ \A a \in Apps : /\ app[a].stage \in {"open", "decided", "quoted", "bound"}
                       /\ (app[a].answer = Nothing) = (app[a].stage = "open")
                       /\ app[a].date \in 1..MaxDates
=============================================================================
