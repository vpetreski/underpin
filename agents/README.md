# The agents' server

An AI agent acts for a signed-in person: it takes in an application, reads what the carriers think, asks for quotes. Then it hands the decision to the person. It is an MCP server in front of API v2,
a process of its own, and it remembers nothing.

It speaks revision 2026-07-28 over Streamable HTTP and no older one. It is built on the official Ruby SDK (`mcp` 1.15.0), whose stable version supports that revision. The SDK does the protocol; `lib/agents/door.rb` does the tokens.

```sh
docker build -t underpin-agents -f agents/Dockerfile .
docker run --rm -p 7580:7580 -e MONOLITH_URL=... -e WEB_URL=... -e AGENT_SECRET=... -e TOKEN_PUBLIC_KEY="$(cat public.pem)" underpin-agents
agents/script/test               # against the real monolith and PostgreSQL. Needs Docker only
BREAK=1 agents/script/test       # takes each control away once and shows that a test notices
```

The one start command, inside the image or in this folder: `bundle exec puma --config puma.rb`. `GET /up` answers when it runs.

| Variable | Meaning | Without it |
|---|---|---|
| `AGENTS_URL` | the address under which clients reach this server, path included. **The monolith needs the same value:** it is the audience of a handed-over token | `http://localhost:7580/mcp` |
| `MONOLITH_URL` | where the token exchange and API v2 are | `http://127.0.0.1:7501` |
| `WEB_URL` | the web app as the person's browser reaches it | `http://localhost:7501` |
| `AGENT_ID`, `AGENT_SECRET` | who this server is to the agencies. `db:seed` of the monolith registers `quoting-agent` with the `AGENT_SECRET` it finds | `quoting-agent`; the secret is needed |
| `TOKEN_PUBLIC_KEY` | the public half of the monolith's `TOKEN_SIGNING_KEY`: `openssl pkey -pubout` | needed |
| `PORT` | | `7580` |

An address that is not on this machine has to be https.

## One call

1. The person, signed in to the web app, gets a token for this server: `POST /session/token` with `audience=agents`, `agent=quoting-agent`, and `scope` to give less than everything. It lives for ten minutes.
2. The client sends it as a bearer token. Without one it gets a 401 that names `/.well-known/oauth-protected-resource/mcp`.
3. For a tool call the server exchanges it at the monolith for a token of API v2: the person in `sub`, the agent in `act`, only the scopes of that one tool. The person's token goes no further.

| Tool | Scope |
|---|---|
| `read_appetite` | `quotes:read` |
| `create_application`, `change_application` | `applications:write` |
| `ask_for_quotes` | `quotes:run` |
| `read_quotes` | `quotes:read` |
| `hand_over_bind` | `quotes:read`; it returns the address of the confirmation page and binds nothing |

When a carrier needs an answer that nobody gave, the result has it under `missing`, with a question for the person and the order not to guess. The name of a business is the only free text in an application. It is
taken in and never given back to the agent.

## Limits

- There is no page on which a client can ask the person for a token by itself (OAuth authorization code). The person fetches the token and hands it over.
- The monolith counts calls per token, 120 a minute, in the memory of one process.
- The agency knows this server, not the model or the program that talks to it.
