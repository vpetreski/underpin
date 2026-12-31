# The demo page

Change one rule and see whose answer changes. The page runs the repository's own prover, evaluator and old method in
the visitor's browser: Ruby 4.1.0 in WebAssembly, in a Web Worker. No server computes anything.

```sh
npm ci
npm run build        # dist/, static files
npm run serve        # http://127.0.0.1:7560/, with the headers of vercel.json
npx playwright install chromium firefox webkit
npm test             # builds, then tests in three browsers at two widths
ruby test/ruby_test.rb   # the cut and the Ruby side, without a browser
```

`dist/` is what gets deployed; it holds its own `vercel.json`.

## The cut

Six carriers would take too long for a page, so `cut/cut.rb` cuts two of them out of `legacy.rb` and `v01.json`, with
five states and 18 class codes. It takes slices of the files and retypes nothing. `test/ruby_test.rb` proves, with the
prover in a closed process, that the cut method, the original method, the cut rulebook and the published rulebook give
the same answer to every applicant that the page allows. It then asks 40,000 random ones without the prover.

After a change to those files: `ruby cut/cut.rb`, then the test.

## Parts

| File | What it does |
|---|---|
| `ruby/desk.rb` | what the page asks of Ruby: a proof, a section, simulated requests, the bound |
| `ruby/date.rb`, `ruby/json.rb` | stand-ins for two libraries that are not in the 18 MB file; tested against the real ones |
| `src/worker.js` | loads Ruby and answers messages |
| `src/ruby-worker.js` | the page's end of it; ends a call that takes longer than 30 seconds |
| `src/app.js` | the page: rulebook, proof, applicant, lever |
| `src/rules.js`, `src/section.js`, `src/scene.js`, `src/lever.js` | drawing |
| `build.mjs` | puts it together; nothing is bundled |

`ruby.wasm` comes from the npm package `@ruby/4.1-wasm-wasi` 2.11.1. The build checks its SHA-256. It is stored twice:
packed with brotli (3.5 MB), and unpacked for a server that does not send the `Content-Encoding` of `vercel.json`.

## Limits

- The lever on the page follows the rule of the real switch, but it is a drawing with no database behind it.
- The proof in the browser runs without the guards of the closed process. What a release depends on is the proof in
  [`proof/`](../proof).
