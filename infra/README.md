# Infrastructure

The AWS platform for the move, as Terraform, and the chart that puts both workloads on Kubernetes.

**This was never applied to an AWS account.** What is tested is the logic of the configuration, with a stand-in for AWS, and the
chart, on a real Kubernetes cluster in containers. What that leaves open is listed at the end.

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
  │   │ migrate (job) │ ── or, with one setting ── lambda:InvokeFunction ──> the same image on Lambda   │
  │   └──────┬────────┘                                                                                 │
  │          │ 5432, TLS                          out: regional NAT gateway; S3 through an endpoint     │
  │ database subnets, no way out                                                                        │
  │   ┌──────▼─────────────────────────┐                                                                │
  │   │ RDS PostgreSQL 18, two zones   │                                                                │
  │   └────────────────────────────────┘                                                                │
  └────────────────────────────────────────────────────────────────────────────────────────────────────┘
     Secrets Manager: owner (migrate only), app and rails (web, jobs, migrate)      one KMS key for all of it
     CloudWatch: one JSON line per event ──> metric ──> alarm ──> SNS topic
```

| Folder | What |
|---|---|
| `terraform/` | `network`, `cluster`, `database`, `registry` (with the CI role), `function` (Lambda), `identity` (one role for one workload), `alarms`. Plain resources, one level of modules |
| `terraform/tests/` | `terraform test` with a mocked provider |
| `chart/` | web, jobs, appetite, and the migration job that runs before them |
| `test/` | the stand-in image, the rules for the chart, the planted mistakes, the drill on kind |
| `run` | every check |

`terraform output -raw helm_values` prints the values the chart needs. A test compares that output with the file the chart is
tested with, so the two cannot drift apart.

## Decisions worth knowing

- **Images by digest only.** Terraform and the chart refuse a tag.
- **No secret passes through Terraform or Helm.** RDS makes and rotates the owner's password. The other two secrets are created
  empty and filled by hand. Each pod's own AWS identity fetches its values.
- **One role for one service account.** The trust policy names cluster, namespace and service account. A pod cannot reach the
  metadata service of its node, so it cannot take the node's role either.
- **A failed migration stops the release** and the old pods keep serving. A rollback does not run migrations, so each migration must
  leave a schema that the release before it can still use.
- **The monolith is ready without the appetite service.** If it were not, one dead service would take the whole site down.
- **Silence is an alarm.** The mismatch alarm is quiet when the log stops. A separate alarm fires when no switch position arrives
  for five minutes.
- **No public entry.** There is no load balancer, domain or certificate here. Nothing can reach `web` until `web.allowFrom` names who may.

## What the bill depends on

No prices, because they change and depend on region and use. In the order worth looking at:

1. RDS: two instances (the standby costs the same as the primary), storage, backups beyond the free amount.
2. The nodes: two to four `m7g.large` and their disks, all day.
3. The EKS control plane, by the hour. It costs more once a version leaves standard support, so the cluster is set to upgrade instead.
4. The NAT gateway: by the hour in each zone it serves, its public addresses, and every gigabyte through it.
5. CloudWatch: log volume first, then what the observability add-on measures for each container, then alarms.
6. Small: KMS requests, three secrets, images in ECR. Lambda costs nothing while nobody asks it.

## What was tested, and how

```
infra/run fast      # under a minute, no Docker: Terraform, chart, 34 planted mistakes
infra/run lambda    # the image with Lambda's start command, in AWS's own emulator
infra/run kind      # about six minutes: the chart on a throwaway cluster called underpin-test
infra/run clean     # after an interrupted run
```

Needs Ruby 3.2 or newer, Terraform 1.17 and, for the last three, Docker, kind and kubectl. Helm and the Lambda emulator are downloaded
once at a fixed version and used only if their SHA-256 is the expected one. Results are JSON on standard output.

- **Terraform:** no public database or Kubernetes API, no wildcard in a permission, everything encrypted with the platform key, no workload
  that can read another one's secret, no image by tag, only one branch that can push images.
- **Planted mistakes:** each check is run once against a copy with the mistake it exists for, and must fail with the right message.
- **On kind,** with about 200 requests a second, half on connections that stay open and half on new ones: install; the pods against
  Kubernetes' `restricted` profile; twelve connections that must work or must not; upgrade; a migration that fails; an appetite pod
  killed, one that hangs, none at all; both web pods evicted at once, which the disruption budget refuses; a node drained; rollback;
  uninstall with nothing left over. All of these must end with zero failed requests. One more step deletes every web pod at once and
  must see failures, to show that the counter works.

## What was not

- **AWS itself.** Quotas, IAM as AWS evaluates it, start-up order, the add-ons and their settings, Pod Identity, the Secrets Store driver,
  the log format the alarm filters expect, and whether an alarm reaches anyone.
- **The real images.** The tests use a stand-in with the same addresses and commands. It has no rules and no database behind it.
- **The network plugin of EKS.** The policies were enforced by kind's. On EKS a new pod is open for the moment until its policy is in place.
- **A load balancer in front of `web`.** It takes longer to learn that a pod is leaving than the cluster does, so the pause before
  shutdown may have to grow.
- **Who the database is.** `sslMode: require` encrypts and does not check the certificate. `verify-full` needs the RDS certificates in the image.
- **Left out:** VPC flow logs, and signing in to the database with IAM instead of a password. Both are worth having in a real account.
- **State.** No backend is configured. A real one needs its own encrypted bucket with locking.
