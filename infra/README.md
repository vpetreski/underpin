# Infrastructure

The AWS platform for the move, as Terraform, and the chart that puts both workloads on Kubernetes.

**This was never applied to an AWS account,** and nothing in this repository applies it. The checks run with invented keys, no AWS
profile and no way to the network. The CI of this repository has no AWS role and no AWS secret; the role for it below is configuration
only. What is tested is the logic of the configuration, with a mocked provider, and the chart, on a real Kubernetes cluster in containers.
What that leaves open is listed at the end.

## What stands where

```
                     GitHub Actions ── signed token of one branch, no stored key ──> ECR (tags cannot move)
                                                                                      │ by digest
  VPC, no public subnet                                                               ▼
  ┌────────────────────────────────────────────────────────────────────────────────────────────────────┐
  │ private subnets, two zones                                                                          │
  │   EKS 1.37                                                                                          │
  │   ┌───────────────┐   HTTP    ┌────────────────────┐                                                │
  │   │ web ×2        │ ────────> │ appetite ×2        │   answers only, starts no connection,          │
  │   │ jobs ×2       │           └────────────────────┘   has no AWS identity                          │
  │   │ migrate (job) │ · · · second route, not usable yet · · · > the same image on Lambda             │
  │   └──────┬────────┘                                                                                 │
  │          │ 5432, TLS                          out: regional NAT gateway; S3 through an endpoint     │
  │ database subnets, no way out                                                                        │
  │   ┌──────▼─────────────────────────┐                                                                │
  │   │ RDS PostgreSQL 18, two zones   │                                                                │
  │   └────────────────────────────────┘                                                                │
  └────────────────────────────────────────────────────────────────────────────────────────────────────┘
     Secrets Manager: owner (migrate), app (web, jobs), tokens (web), rails (all three)   one KMS key for all of it
     CloudWatch: one JSON line per event ──> metric ──> alarm ──> SNS topic
```

| Folder | What |
|---|---|
| `terraform/` | `network`, `cluster`, `database`, `registry` (with the CI role), `function` (Lambda), `identity` (one role for one workload), `alarms`. Plain resources, one level of modules |
| `terraform/tests/` | `terraform test` with a mocked provider |
| `chart/` | web, jobs, appetite, and the migration job that runs before them |
| `test/` | the rules for the chart, the planted mistakes, the drill on kind |
| `run` | every check |

`terraform output -raw helm_values` prints the values the chart needs. A test compares that output with the file the chart is
tested with, so the two cannot drift apart.

## Decisions worth knowing

- **Images by digest only.** Terraform and the chart refuse a tag.
- **No secret passes through Terraform or Helm.** Four secrets are created empty and filled by hand, and each pod's own AWS
  identity fetches its values. RDS keeps the password of the master user itself; no workload may read it.
- **One role for one service account.** The trust policy names cluster, namespace and service account. A pod cannot reach the
  metadata service of its node, so it cannot take the node's role either.
- **A failed migration stops the release** and the old pods keep serving. A rollback does not run migrations, so each migration must
  leave a schema that the release before it can still use.
- **The monolith is ready without the appetite service.** If it were not, one dead service would take the whole site down.
- **Silence is an alarm.** The alarm for a different answer is quiet when the log stops. A separate alarm fires when no switch position arrives
  for five minutes.
- **No public entry.** There is no load balancer, domain or certificate here. Nothing can reach `web` until `web.allowFrom` names who may.

## Before the first release

RDS has no superuser, and `monolith/db/roles.sql` was written for one. The master user has to be told to become a member of the roles it
makes, otherwise `create database ... owner` is refused. Once, from inside the network:

```
PGOPTIONS="-c createrole_self_grant=set,inherit" psql -d postgres -v owner_password=... -v app_password=... -f monolith/db/roles.sql
```

Then put both passwords, the Rails secret and the token key into the four secrets. This was tried with a master user of the same rights on
PostgreSQL 18.7, not on RDS.

## What the bill depends on

No prices, because they change and depend on region and use. In the order worth looking at:

1. RDS: two instances (the standby costs the same as the primary), storage, backups beyond the free amount.
2. The nodes: two to four `m7g.large` and their disks, all day.
3. The EKS control plane, by the hour. It costs more once a version leaves standard support, so the cluster is set to upgrade instead.
4. The NAT gateway: by the hour in each zone it serves, its public addresses, and every gigabyte through it.
5. CloudWatch: log volume first, then what the observability add-on measures for each container, then alarms.
6. Small: KMS requests, four secrets and the one of RDS, images in ECR. Lambda costs nothing while nobody asks it.

## What was tested, and how

```
infra/run fast      # under a minute, no Docker: Terraform, chart, 37 planted mistakes
infra/run kind      # about ten minutes: both real images on a throwaway cluster called underpin-test
infra/run clean     # after an interrupted run
```

Needs Ruby 3.2 or newer, Terraform 1.17 and, for the last two, Docker, kind and kubectl. Helm is downloaded once at a fixed version and
used only if its SHA-256 is the expected one. Results are JSON on standard output.

- **Terraform:** no public database or Kubernetes API, no wildcard in a permission, everything encrypted with the platform key, no workload
  that can read another one's secret, no image by tag, only one branch that can push images.
- **Planted mistakes:** each check is run once against a copy with the mistake it exists for, and must fail with the right message.
- **The alarms:** a test of the monolith (`monolith/test/quoting/events_test.rb`) holds the lines the program writes against the patterns that
  stand in Terraform. A field or a word that changes on one side only fails there.
- **On Lambda,** the image answers in AWS's emulator (`appetite/test/image_check.rb`). A test here holds Terraform to the same start command.
- **On kind,** a signed-in person writes applications and asks for quotes all the time, half on connections that stay open and half on
  new ones, with PostgreSQL 18 behind it: install; the pods against Kubernetes' `restricted` profile; twelve connections that must work
  or must not; one carrier moved to the service with the real commands and the certificate inside the image; upgrade; a migration that
  fails; an appetite pod killed, one that hangs, none at all; both web pods evicted at once, which the disruption budget refuses; a node
  drained; rollback; uninstall with nothing left over. All of these must end with zero failed requests and no answer that differs from the
  legacy code. One more step deletes every web pod at once and must see failures, to show that the counter works. The two versions of each
  image differ in a label only.

## What was not

- **The drill since its last change.** It now moves the switch as an operator, plants answers in a row, and holds the log lines of the real
  containers against the patterns of the alarms (`alarms_can_hear`). In this form it has not run yet.
- **AWS itself.** Quotas, IAM as AWS evaluates it, start-up order, the add-ons and their settings, Pod Identity, the Secrets Store driver,
  the log format the alarm filters expect, and whether an alarm reaches anyone.
- **A silent service at a later rulebook.** The monolith compares with the legacy code at the first rulebook only. Once a carrier is at a
  later one, an answer that does not come is neither counted nor logged, and the alarm `failed` does not hear it.
- **The agents' server.** The chart has two workloads, `web` with its jobs and `appetite`. The server for agents (`agents/`) is not in it, and `AGENTS_URL`, which `web` needs for it, is not set.
- **Lambda as the monolith's route.** The function's address answers only requests signed with an AWS identity, and the monolith does not sign.
  The permission is there, the signature is not. Kubernetes is the route that works.
- **A migration that changes something under load.** The second release finds nothing to migrate.
- **One jobs process of two that hangs.** One that dies is started again. When all of them stand still, no switch position arrives and the
  alarm for silence fires. While one still works, nobody notices the other.
- **The network plugin of EKS.** The policies were enforced by kind's. On EKS a new pod is open for the moment until its policy is in place.
- **A load balancer in front of `web`.** It takes longer to learn that a pod is leaving than the cluster does, so the pause before
  shutdown may have to grow.
- **Who the database is.** `sslMode: require` encrypts and does not check the certificate. `verify-full` needs the RDS certificates in the image.
- **Left out:** VPC flow logs, and signing in to the database with IAM instead of a password. Both are worth having in a real account.
- **State.** No backend is configured. A real one needs its own encrypted bucket with locking.
