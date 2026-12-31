# Threat model

What an attacker could do, what stops it, and which test fails without it. `BREAK=1 monolith/script/test` and `BREAK=1 agents/script/test` take the controls away one at a time.

**Protected:** the decision to bind, because it costs money and cannot be taken back. An agency's applications, quotes and policies. The rules by which carriers say yes or no. The record of who did what.

**From whom:** another agency. An agent that is mistaken, steered by text it read, or taken over. Somebody who holds a stolen token. A colleague who goes too far alone. An applicant who writes orders into a form. Not from whoever runs the
machines, owns the tables or holds the signing key.

Tests are in `monolith/test`, those marked A in `agents/test/agents_test.rb`.

| Threat | Control | Test |
|---|---|---|
| **An agent binds** | The one bind refuses every token with `act`. The scope cannot be had by exchange, nor handed to an agent. The bind wants a confirmation that only the web app signs, for this session, quote and price | `doors/agent_at_every_door_test`, `policies/bind_test`, A `an_exchanged_token_binds_nowhere` |
| **A token is used where it was not meant to be** | One audience each. What a person hands to an agent opens no API; what the agent gets for it opens only v2 | `access/token_exchange_test`, A `only_a_token_for_this_server` |
| **An agent gets more than it needs** | Scopes are what the person gave, the agency allows and the one tool needs. Asking for more is refused, not cut down | `access/token_exchange_test`, A `each_tool_gets_its_scopes`, `may_only_read` |
| **An agent nobody named** | `may_act` names one agent, which proves itself with a secret. An agency can turn it off | `access/token_exchange_test`, A `only_the_agent_that_the_person_named` |
| **An exchanged token is exchanged again** to live longer or go further | A token with `act` is refused, also one for the right audience | `access/token_exchange_test`, A `not_exchanged_again` |
| **A token outlives its person** | The exchange and every API call look the session up. Signing out ends all of them at once. The list of tools, the same for everybody, can still be read until the token runs out | `doors/web_test`, A `after_the_person_signed_out` |
| **One agency reads another** | Row-level security, forced, for a role that owns nothing. No tenant set means no rows | `access/tenant_wall_test`, A `nothing_of_another_agency` |
| **An order hidden in a business name** | The name is never given back to an agent. If it came in some other way, the agent still could not bind, approve or move the switch | A `an_instruction_in_a_business_name` |
| **An agent invents an answer** and gets a wrong price | A missing answer is named with a question, and every description says to ask. This is a request, not a barrier: see below | A `a_missing_answer_is_named` |
| **Somebody without the right moves the switch or changes rules** | Roles `operator` and `rules_approver`, looked up at that moment. The application cannot give one: only the owner of the tables can | `access/roles_test`, `quoting/switch_test`, `quoting/rule_changes_test` |
| **One person changes the rules alone** | Whoever moves the switch to changed rules needs the approval of somebody else, even with both roles | `quoting/rule_changes_test` |
| **The approver is shown something else than what is signed** | The digest covers both rulebooks, the summary and the full list | `quoting/rule_changes_test` |
| **Another program or rulebook runs than the one that was proved** | The switch hashes the files when it is moved and pins the evaluator; another one's answer is a failed answer | `quoting/switch_test`, `quoting/shadow_test`, `quoting/dead_service_test` |
| **The record is changed** | The application can only add entries and seals. A job seals the new entries, and each seal contains the hash of the one before. `bin/rails audit:verify` checks the chain and reports an entry without a seal with its age | `access/audit_test` |
| **A refused attempt leaves no trace** | A refused bind, move and approval are written although their transaction was undone | `doors/v2_test`, `quoting/switch_test`, `quoting/rule_changes_test` |
| **A web page uses somebody's browser** | A form token in the web app. The agents' server checks `Origin` and `Host` | `doors/web_test`, A `a_page_of_another_site` |
| **Secrets in a log** | Rails filters them. The agents' server writes method, tool, status and time, and only names it knows | A `no_token_no_secret_and_no_applicant` |
| **An agent runs wild** | 120 exchanges a minute for one token, and every call needs one | A `runs_wild` |

## What remains open

- **An entry of the audit is not in the chain at once.** Until the job has sealed it, about a second, it is as safe as any other row: whoever owns the table can change or remove it unseen. If the job stands still, that time grows; `audit:verify` fails when an entry has waited for more than a minute, but somebody has to run it: no schedule here does.
- **The end of the audit chain can be cut off** by whoever owns the table. Only a head that was noted elsewhere shows it. `audit:verify` prints the head; nothing here keeps it elsewhere.
- **There is no real identity provider.** Passwords, no second factor, no recovery. Two people means two accounts: one person with two accounts passes.
- **No OAuth sign-in for agents.** The person copies a token to the agent. Whoever intercepts it can use it for ten minutes as far as the agents' server allows, which means everything but binding. Tokens are not tied to the client that holds them.
- **One signing key.** It has no id, so changing it ends every running token at once, and the public half is copied by hand. Whoever has it can sign anything except a live session.
- **An invented answer looks like a real one.** The audit shows that an agent sent it, not where the agent had it from. The page before the bind shows the business, carrier, price and cover, not every answer.
- **The agency sees one agent for everybody.** The program or model behind the agents' server is not known to the monolith. Turning it off turns it off for all.
- **A certificate is as good as the place it lies in.** Whoever can write `reports/` can write a certificate that says "equal". The hashes tie it to the files, not to the prover's run. Later rules still need two people; the first move does not.
- **The person who holds the owner's database password** can give roles, read every agency and undo each control here. So can whoever deploys.
- **The rate limit counts in one process.** With several, an agent gets the limit once for each. There is none on reading v2 with a token that is still good.
- **Nothing is encrypted by the application itself.** Backups and disks need that from the platform.
