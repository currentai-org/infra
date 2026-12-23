# Otari in staging

A second Otari, on Postgres, in the staging environment. It exists to try new images, policies and the move from SQLite
to Postgres before production does. **Nothing here has been deployed.** Prices and repository state are from 2026-12-23.

## What it is

| Part | Staging | Production today |
| --- | --- | --- |
| Address | `otari.stg.currentai.cloud` | `otari.currentai.cloud` |
| Region, network, cluster | `eu-north-1`, its own | `eu-west-3`, its own |
| Image | `build-18`, then one with Auto as [a second step](#second-step-the-image-with-auto) | `build-18` |
| Otari's data | Database `otari` on the staging Aurora cluster, with its own login | SQLite file on a volume |
| Policy releases | The same database, schema `cai_overlay` | `/data/otari-spike-policy.db` on the same volume |
| Models | A stand-in that costs nothing | Real providers |
| Way out to the internet | None | HTTPS to anywhere |
| Secrets | `stg/otari`, and passwords Terraform makes | `prd/otari` |

No production data is copied. Staging starts empty: no people, keys or policy.

**Staging has no cluster at the moment.** The `Destroy Staging` workflow removed it on 2026-12-11, so bringing up Otari
means bringing the environment back: network, cluster, Aurora, cache and load balancers. `argo/bootstrap/staging-bootstrap.yaml`
starts only what Otari needs. Every other app stays parked: Pangolin, currentbot, agent-service, Grafana, Prometheus,
Loki and Promtail.

## Why Aurora

| | Aurora in the staging stack (chosen) | A small RDS instance | Postgres in the cluster |
| --- | --- | --- | --- |
| Monthly cost | $52, and `terraform/environments/staging` already creates it | $14 (`db.t4g.micro`, 20 GB) | $1 to $2 for the disk |
| Backups | Automatic, any moment in the last 7 days | The same | Ours to build and test |
| Upkeep | None | None | Ours: updates, disk, recovery |
| Work to add | One database and login | A new Terraform module | A new chart or operator |
| Same as production would use | Yes: production has the same module | No | No |

The other two only save money if Aurora is also taken out of the staging stack. Aurora is worth the $40 to $50 because it
rehearses the move production would make.

The overlay supports this from `build-16` on: it reads `CAI_POLICY_DATABASE_URL`, and makes its schema at first start.

## What Otari cannot do in staging

- **Spend.** `allowHttpsEgress: false` leaves it only DNS, the database and the stand-in model. A provider key added by
  mistake has nowhere to go.
- **Reach production.** Different region, network, cluster, database, secrets and External Secrets role. The two share an
  AWS account and the image registry.
- **Use the database admin login.** Only the set-up job reads it. Otari's login owns the `otari` database and nothing else.
  Someone who can read secrets in the `currentai-otari` namespace can read both.

The database connection is encrypted, but the server's certificate is not checked (`sslmode=require`).

To try real models: make a **separate** key at the provider with a small monthly cap, add it to `stg/otari`, name it in
`OTARI_CONFIG_YAML` in `argo/environments/staging/otari-values.yaml`, and set `allowHttpsEgress: true`.

## What sets off a deploy

| Action | What runs | What changes |
| --- | --- | --- |
| Push a feature branch | `Helm Lint and Verify` (lint only) | Nothing. The branch and its commits are public |
| Open a pull request | Nothing: no workflow listens for pull requests | Nothing |
| Merge into `stg` | `Helm Lint and Verify` | Staging, by itself, once its cluster exists. Today nothing |
| Merge into `main` | `Helm Lint and Verify` | **Production, by itself.** Argo CD there follows `main` |
| Publish a GitHub release | `Deploy Terraform` | **Production infrastructure.** Staging too, only if the variable `ENABLE_STAGING_DEPLOY` is `true` (unset) |
| Run `Deploy Terraform` by hand | Terraform apply, then the Argo CD root app | The environment picked. **The menu starts on `production`** |
| Run `Destroy Staging` by hand | Terraform destroy | Staging only |
| A new Otari image is published | Nothing here | Nothing, until an `image.tag` here names it |

- GitHub suggests `main` as the target of a new pull request. **Set it to `stg`.**
- **Never publish a release from `stg` while it is behind `main`.** Its older copy of `Deploy Terraform` has no choice of
  environment: it would build staging and apply production's Terraform in one go.
- The root `README.md` says staging follows `dev`. The Argo CD files say `stg`, and those are what count.

## Before the first deploy

By hand, in this order:

1. **Agree on staging with its owners.** The parked apps belong to other people.
2. **`stg/otari` in Doppler**, synced to AWS Secrets Manager in `eu-north-1`. New values, never production's:

   | Name | Make it with |
   | --- | --- |
   | `OTARI_MASTER_KEY` | `openssl rand -hex 32` |
   | `OTARI_SECRET_KEY` | `openssl rand -base64 32 \| tr '+/' '-_'` |
   | `OTARI_PROVIDER_ACCOUNT_PEPPER` | `openssl rand -base64 32` |

   Keep `OTARI_SECRET_KEY` somewhere that outlives staging: a restored database is unreadable in part without it.
3. **Check that `stg/cai-infra` and `stg/pangolin` still exist** in `eu-north-1`. Terraform stops without them, Pangolin's
   included.
4. **Certificate.** Check that the one in `argo/environments/staging/ingress-values.yaml` still exists and covers
   `otari.stg.currentai.cloud`. If not, issue one in `eu-north-1` and change `certificateArn`.
5. **Access to the cluster.** Terraform gives it only to the role GitHub Actions uses. Anyone who will run the `kubectl`
   steps below needs an EKS access entry.

## First deploy

This goes out on `build-18`, the version production runs. Change nothing about the image until every check below passes:
then a fault is staging's or Postgres's, and not the new image's.

1. **Bring `stg` up to `main`.** It was 12 commits behind when this was written, and the two merge without conflicts. Until
   then `Deploy Terraform` can't be run by hand from `stg`, Terraform still asks for the retired agent-service's secret,
   and its two addresses are still in `argo/environments/staging/ingress-values.yaml`. No cluster is listening yet.
2. Actions, `Deploy Terraform`, **Run workflow**. Branch: `stg`. Environment: **`staging`**. Read both twice. If AWS
   refuses the sign-in, the role does not accept the `stg` branch: earlier runs were all from `main` or a release.
3. Watch Argo CD bring up `storage-class`, `monitoring-resources`, `currentai-otari` and `currentai-ingress`.
   `currentai-otari` can fail and retry for a few minutes while the secrets arrive.
4. In Route 53 (zone `currentai.cloud`), point `otari.stg` and `argo.stg` at the load balancers. Their names change each
   time staging is rebuilt:

   ```sh
   aws eks update-kubeconfig --region eu-north-1 --name staging-cluster
   kubectl get ingress -A
   ```

## Checks

```sh
URL=https://otari.stg.currentai.cloud
curl -fsS $URL/api/v1/health/readiness
kubectl -n currentai-otari logs job/otari-database-setup     # "database otari and its login are ready"
read -rs MASTER   # OTARI_MASTER_KEY from stg/otari
auth="Authorization: Bearer $MASTER"

# The stand-in answers. The master key has to say for whom, so make a test user first.
curl -fsS $URL/api/v1/users -H "$auth" -H 'Content-Type: application/json' -d '{"user_id":"tester"}'
curl -fsS $URL/api/v1/chat/completions -H "$auth" -H 'Content-Type: application/json' \
  -d '{"model":"standin:stand-in-small","user":"tester","messages":[{"role":"user","content":"hello"}]}'

# Publish and switch on a first policy. Until then, everyone but the master key is refused every model.
curl -fsS $URL/api/v1/policy-releases -H "$auth" -H 'Content-Type: application/json' \
  -d '{"document":{"org_defaults":{"allowed_models":["standin:*"]}},"reason":"first staging policy","activate":true}'

# A member's own key. Test with this one too: the master key skips the policy, so it works when members are locked out.
curl -fsS $URL/api/v1/keys -H "$auth" -H 'Content-Type: application/json' -d '{"user_id":"tester","key_name":"checks"}'
read -rs MEMBER   # "key" from that answer
member="Authorization: Bearer $MEMBER"
curl -fsS $URL/api/v1/chat/completions -H "$member" -H 'Content-Type: application/json' \
  -d '{"model":"standin:stand-in-small","messages":[{"role":"user","content":"hello"}]}'

# It is still there after a restart.
kubectl -n currentai-otari rollout restart deployment/otari
kubectl -n currentai-otari rollout status deployment/otari
curl -fsS $URL/api/v1/policy-releases -H "$auth"

# No way out: this must time out.
kubectl -n currentai-otari exec deployment/otari -- python -c \
  "import urllib.request; urllib.request.urlopen('https://api.openai.com', timeout=5)"
```

## Second step: the image with Auto

A separate change with its own pull request, after the first deploy has passed its checks. With Auto, people pick "auto"
and Otari chooses the model for each message. **There is no published image with Auto yet.**

1. **Read [Rollback](#rollback) first,** note the id of the policy release in use, and take a dump:

   ```sh
   curl -fsS $URL/api/v1/policy-releases/active -H "$auth"   # "release_id"
   ```

2. **Change `argo/environments/staging/otari-values.yaml`,** and nothing else with it: the new `image.tag`, and a second
   stand-in model with its own price, so that Auto has something to choose between.
3. **Check that nothing changed.** Repeat the checks above, with the member's key too. The new image alone turns nothing on.
4. **Turn Auto on,** as a separate action.
5. **Practise the rollback** below once, while only stand-ins depend on it.

## Backup and restore

Aurora keeps every moment of the last 7 days. Restoring that way makes a **new** cluster beside the old one, so it is for
losing the whole server. For Otari alone, take a dump. One file holds Otari's data, the policy releases and their
history. It leaves out any other schema added to this database later.

Take one before every image change:

```sh
kubectl -n currentai-otari apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: {name: pg}
spec:
  restartPolicy: Never
  activeDeadlineSeconds: 3600
  automountServiceAccountToken: false
  securityContext: {runAsNonRoot: true, runAsUser: 70, runAsGroup: 70, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: pg
      image: docker.io/library/postgres:16-alpine
      command: [sleep, "3600"]
      envFrom: [{secretRef: {name: otari-database}}]
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
EOF
kubectl -n currentai-otari wait --for=condition=Ready pod/pg
kubectl -n currentai-otari exec pg -- sh -c 'pg_dump -Fc -n public -n cai_overlay "$OTARI_DATABASE_URL"' > otari-staging.dump
```

To restore, stop Otari first. Argo CD undoes a `kubectl scale`, so commit `replicaCount: 0` to
`argo/environments/staging/otari-values.yaml` on `stg`. Then start the `pg` pod again and:

```sh
kubectl -n currentai-otari exec pg -- sh -c \
  'psql -v ON_ERROR_STOP=1 "$OTARI_DATABASE_URL" -c "DROP SCHEMA IF EXISTS cai_overlay, public CASCADE"'
kubectl -n currentai-otari exec -i pg -- sh -c \
  'pg_restore --no-owner --exit-on-error -d "$OTARI_DATABASE_URL"' < otari-staging.dump
kubectl -n currentai-otari delete pod pg
```

Take `replicaCount: 0` out again. Dumps hold personal data and keys: keep them out of this repository, which is public.

## Rollback

**Turn Auto off first, then change the image.** With Auto on, going back to `build-18` makes every model request from
members fail, including for models picked by hand: `build-18` cannot read a policy with Auto in it. Reverting the commit
that brought the new image, on its own, does exactly that.

1. **Policy.** Go back to a release without Auto. This also works for any other policy trouble:

   ```sh
   curl -fsS $URL/api/v1/policy-releases/rollback -H "$auth" -H 'Content-Type: application/json' \
     -d '{"target_release_id":"rel_...","reason":"why"}'
   ```

2. **Check that Auto is gone.** The release now in use must be the one you chose:

   ```sh
   curl -fsS $URL/api/v1/policy-releases/active -H "$auth"
   ```

3. **Image.** Put the old `image.tag` back in `argo/environments/staging/otari-values.yaml` on `stg`. Argo CD does the
   rest, with a short outage. Then ask for a model with the member's key, as in the checks.
4. **Database.** Going between `build-18` and the Auto image needs no restore. In general an older image may not start on
   a database a newer one has changed: then restore the dump from before the change. Never restore a dump taken with Auto
   on under `build-18`.

**If the image went back first:** members get "Internal Server Error" for every model. **Argo CD and the health check still
show green, and the master key still gets answers,** so only a member's key shows it. Either:

- put the newer image back and start again at step 1, or
- quicker, if you noted the id of a release without Auto: run the `rollback` command above on `build-18`. It works there.

Once Auto has been on, `build-18` works but cannot list the release history, and going back to a release with Auto breaks
it again.

## Taking it down

**Otari only:** on `stg`, set `otari-ingress` to disabled in `argo/environments/staging/ingress-values.yaml` and remove
`argo/apps/staging/otari.yaml`. The namespace, the database and its login stay.

**All of staging**, which is also how to stop paying for it:

1. Take a dump if anything matters. The workflow deletes Aurora, its backups included, and keeps no last copy.
2. Actions, `Destroy Staging`, type `destroy`. The last one took 13 minutes.
3. Delete the `otari.stg` and `argo.stg` records in Route 53. Keep `stg/otari` if staging will come back.

To bring it back, run `Deploy Terraform` again, point the records at the new load balancers, and restore the dump.

## Monthly cost

US dollars, `eu-north-1` (Stockholm), on demand, 730 hours, before tax and credits. Unit prices are from
AWS's public price files (`pricing.us-east-1.amazonaws.com/offers/v1.0/aws/<service>/current/eu-north-1/index.json`),
published 10 to 22 December 2026. Quantities are estimates: nobody has measured this environment.

| Line | Unit price | Assumed | Per month |
| --- | --- | --- | --- |
| EKS cluster | $0.10/h | 1 | 73.00 |
| Machines (`c5a.large`) | $0.082/h | 2, picked by EKS | 119.72 |
| EKS Auto Mode fee on them | $0.00984/h | 2 | 14.37 |
| Their disks (gp3) | $0.0836/GB | 2 × 80 GB | 13.38 |
| NAT gateway | $0.046/h, $0.046/GB | 1, 20 GB | 34.50 |
| Load balancers | $0.02394/h, $0.0076/LCU-h | 2 (public, admin), nearly idle | 36.06 |
| Public IPv4 addresses | $0.005/h | 5 | 18.25 |
| Aurora Serverless v2 | $0.14/ACU-h | 0.5 ACU, the minimum | 51.10 |
| Aurora storage and I/O | $0.11/GB, $0.21/million | 1 GB, 5 million | 1.16 |
| Valkey cache (Otari doesn't use it) | $0.089/GB-h | 0.1 GB, the minimum | 6.50 |
| Cluster logs in CloudWatch | $0.54/GB | 15 GB | 8.10 |
| Encryption key and 4 secrets | $1.00, $0.40 each | | 2.60 |
| **Total** | | | **378.74** |

- With one machine instead of two: about **$305**. Otari, Argo CD and External Secrets may well fit on one.
- Otari's own part is small. Nearly all of this is having a staging environment at all.
- **Off when idle:** only destroying staging saves real money. It then costs about **$1** a month, for secrets. Running, it
  costs about $0.52 an hour, so 10 hours on 22 days is about $115, with a rebuild each time.
- Stopping only Otari saves nothing certain: at most one machine, about $74.
- Easy to trim: the unused cache (`enable_serverless_redis = false`, $6.50) and Argo CD's public address ($25).

## Adding services later

Nothing else is built here. A later service would get its own chart, namespace and address, and its own database and login
on the same Aurora, made by a job like `charts/otari/templates/database-setup.yaml`. Expect about one more machine ($87 a
month) for a handful of them.
