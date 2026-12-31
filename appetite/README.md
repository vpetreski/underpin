# Appetite service

Answers one question: does this carrier want this applicant? The rules are data, the evaluator is two small files, and both are named by a hash in every answer.

```
curl -s localhost:8080/v1/decisions -d '{"rulebook":"<id>","facts":{...}}'
{"rulebook":"<id>","outcome":"refer","field":null,"reason":"revenue_needs_review","evaluator_source":"..."}
```

| Status | When |
|---|---|
| 200 | an answer |
| 409 | the service does not hold that rulebook. It never uses another one |
| 422 | the facts are not complete or outside the declared domain. `fields` names them, without their values |
| 400, 404, 405, 413 | not a request it can read |

All 24 facts have to be sent. A missing answer is `null`; a field that is not there is a mistake. Dates are Julian day numbers (`Date#jd`).

**Rulebooks.** `rulebooks/v01.json` is what the old code does. Each later version repairs one mistake; `history.json` says which one, why, and shows an applicant whose answer changes. The id of a rulebook is `shasum -a 256` of its
file. The source is `rulebooks/build.rb`: change it, run it, and a published version must come out unchanged.

**Run.**

```
docker build -t underpin-appetite appetite
docker run --rm -p 8080:8080 --read-only underpin-appetite
```

On Lambda the same image starts with the command `bundle exec aws_lambda_ric lambda.Appetite::Lambda.call` and expects events of a function URL or an HTTP API (payload format 2.0). This was tested with the runtime interface emulator,
not on AWS. The emulator says nothing about permissions, cold starts or scaling.

**Test.** Both need Docker; the second also needs Ruby.

```
appetite/test/run.sh                 # rules, dates, service, 200,000 random applicants against the old code
ruby appetite/test/image_check.rb    # the image over HTTP and through the Lambda emulator
```
