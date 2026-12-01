# charts/pangolin — local patches vs. upstream

Vendored from [`fosrl/helm-charts`](https://github.com/fosrl/helm-charts), tag `pangolin-0.1.0-alpha.1`
(commit `5acaf16c6e2841664668b2c5b044484dcbd0a5b9`), full `charts/pangolin` subtree copied verbatim,
then patched. This document is the diff-vs-upstream summary for re-basing on a future upstream bump —
read it before touching anything in this directory, and update it in the same PR as any further patch.

Written for CUR-1266's "managed" local-inference endpoint kind (a user's llama.cpp server, reached
through a Pangolin tunnel). The companion plan document has the full staging rollout design,
hostnames, and rollout order; this file is scoped to *what differs from upstream and why*.

**If you don't already know what Pangolin does or why this chart is shaped the way it is, read
`pangolin/ARCHITECTURE.md` in the `aipotluck.org` repo first.** It has the system map and two
sequence diagrams (pairing a device, serving one inference request), and explains the two constraints
that drive most of the decisions below: the three containers must share a network namespace (which is
why `deployment.mode: single`), and there are three distinct network paths whose hostnames are easy to
confuse. This file assumes that context.

## Why vendor instead of referencing the chart remotely

The repo's own convention (see `../../README.md`) is to hand-write charts, and the original design
pass for this work considered referencing `fosrl/helm-charts`'s published chart directly via a
multi-source ArgoCD Application instead of vendoring it — less to maintain, no local diff to carry.
That doesn't work here: the chart needs a real patch to route any traffic at all in the deployment
mode this repo can support (B1 below), and a multi-source Application can't apply a patch to a remote
chart's templates. Vendoring from **git**, not the release tarball, was deliberate too — the git tree
carries the chart's own `tests/` suite (a real `helm unittest` corpus, 27 files, ~400 assertions), so
our patch stays covered by upstream's own regression tests rather than an untested black box.

## B1 — standalone Traefik cannot route per-device traffic as shipped

**File patched:** `templates/deployment-single.yaml` (the Traefik container block).

Upstream wires `--providers.kubernetescrd` and `--providers.kubernetesingress` into every Traefik
container it starts, in both `templates/deployment-traefik.yaml` (the `deployment.mode=multi`
template) and `templates/deployment-single.yaml` (the `mode=single` template this repo actually
renders — see "deployment.mode: single, not multi" below for why). Those two providers only ever
produce routers under `deployment.type=controller` — that's the only mode `templates/rbac.yaml`
grants Traefik's ServiceAccount *any* RBAC at all (`rbac.yaml:3-4`: `$renderController := and
.Values.controller.enabled (eq .Values.deployment.type "controller")`). Under our
`standalone`/`single` deployment, those two providers have no RBAC, watch CRDs we never install
(no cluster-wide Traefik CRDs — out of scope, see "Why standalone, not controller" below), and —
more importantly — are simply the wrong mechanism regardless of RBAC: Pangolin programs per-device
tunnel routes itself and expects Traefik to pull them from its own HTTP API
(`GET /api/v1/traefik-config` on Pangolin's internal-api port), enforced by the `badger` Traefik
plugin, which checks each request's resource access token. Neither the HTTP provider nor the plugin
exists anywhere in the upstream template for any deployment shape this repo can run. Without this
patch, standalone/single mode renders a Traefik that starts, passes its own health probe (once
combined with the fix below), and routes *nothing* — every per-device hostname 404s forever.

The patch removes the two unusable Kubernetes providers and adds:

```
--entrypoints.traefik.address=:{{ $tf.config.adminPort | default 8085 }}
--providers.http.endpoint=http://127.0.0.1:{{ $root.Values.pangolin.service.ports.internalApi | default 3001 }}/api/v1/traefik-config
--providers.http.pollInterval=5s
--experimental.plugins.badger.moduleName=github.com/fosrl/badger
--experimental.plugins.badger.version=v1.4.1
```

`127.0.0.1` is deliberate, not a placeholder: under `deployment.mode=single` the pangolin, gerbil,
and traefik containers share one Pod (and therefore one network namespace), and the chart's own
gerbil container already talks to Pangolin's internal API the same way
(`--remoteConfig=http://127.0.0.1:3001/api/v1/`, see `deployment-single.yaml`'s gerbil `args`) — this
patch just does the same thing for Traefik.

The `--entrypoints.traefik.address` line matters independently of routing: the chart's shipped
readiness/liveness probes target port 8085 via Traefik's `--ping=true`, but ping binds to an
entrypoint literally named `traefik` by default, and nothing in the upstream args ever creates one.
Without this line the shipped probes can never pass, chart-wide, regardless of B1's routing fix —
confirmed by reading Traefik's own `--ping` documentation and corroborated by the mismatch between
the probe's target port and the args list.

This mirrors what CUR-1266's local Docker Compose stack already does
(`aipotluck.org/pangolin/config/traefik/traefik_config.yml`), translated from Traefik's static-config
YAML syntax to the CLI-args form this chart's Deployment templates use.

**Not patched (deliberately): `templates/deployment-traefik.yaml`.** That template only renders
under `deployment.mode=multi` (`{{- if and .Values.traefik.enabled (eq .Values.deployment.type
"standalone") (eq .Values.deployment.mode "multi") }}`), which this repo does not use (see B3/
"deployment.mode: single" below) and carries the identical defect unpatched. If a future change
switches this chart to `mode: multi`, that template needs the same patch applied first.

**Regression coverage:** `tests/currentai_b1_single_traefik_routing_test.yaml` (new). Upstream's own
`tests/standalone_traefik_test.yaml` only exercises the multi-mode template, so there was zero
existing coverage for what we actually render. Verified the new test suite is a real check, not one
that can't go red: reverted the patch locally, confirmed all 5 assertions fail with the exact
"missing arg" diagnostics, then restored the patch and confirmed all 5 pass again.

## B2 — `SERVER_SECRET` is unstable under ArgoCD's render-only `helm template`

**File added:** `templates/externalsecret.currentai.yaml`.

`templates/_helpers.tpl`'s `pangolin.app.secretValue` helper resolves the app secret with a
`lookup "v1" "Secret" ...` call, falling back to `randAlphaNum` when the lookup finds nothing. ArgoCD
renders manifests with `helm template`, not `helm upgrade` — and `lookup` always returns nil under
`helm template` (it needs a live cluster connection `helm template` never opens), so the `else`
branch fires on *every* render, regardless of what's actually running.

Checked the actual blast radius rather than assuming a worst case: `templates/deployment-single.yaml`
has no `checksum/secret` (or `sha256sum`/`rollme`) annotation anywhere, so a Secret content change
does **not** roll the pod — `SERVER_SECRET` is read once as an env var at container start and stays
stable for the pod's lifetime. Live sessions are not dropped every reconcile. What actually happens
every reconcile: the rendered Secret's content differs from the live one, ArgoCD sees permanent
drift, and `selfHeal: true` keeps re-applying it — so the Application never reaches a stable Synced
state, and `helm template | diff` is useless as a review tool since every render differs. The real
bite is every **pod restart** (deploy, node drain, OOM kill, image pull) picking up whatever random
value the Secret happens to hold at that instant, invalidating every session cookie and resource
access token at an unpredictable moment — for a service whose resource tokens are the sole gate on
per-device endpoints, a silent auth-wide reset with no operator signal.

The fix doesn't work around the defect, it sidesteps it entirely: `templates/secrets.yaml` (the
generated-Secret template) is gated on `{{- if and (not .Values.pangolin.secret.existingSecretName)
.Values.pangolin.secret.generated.create }}` — setting `pangolin.secret.existingSecretName` (done in
`argo/environments/staging/pangolin-values.yaml`) skips that entire template, so the `randAlphaNum`
call is never reached at all; there is no random value anywhere in the render. The
`externalsecret.currentai.yaml` template added here creates a Secret of that same name, sourced from
AWS Secrets Manager via the `aws-secretsmanager` ClusterSecretStore (the same `dataFrom.extract`
whole-secret pattern `charts/agent-service/templates/externalsecret.yaml` already uses) — identical
content on every render and every pod restart.

Gated behind `currentai.serverSecretExternalSecret.enabled` (default `false`, so vendoring this
chart changes nothing for anyone using it with different values); fails fast at render time if
enabled without `pangolin.secret.existingSecretName` also set, so the two can't silently drift apart.

**Regression coverage:** the render-twice-diff test below. Confirmed: `helm template` run twice
against `argo/environments/staging/pangolin-values.yaml` is byte-identical, and zero `kind: Secret`
documents appear anywhere in the render.

```bash
helm template pangolin charts/pangolin -f ../../argo/environments/staging/pangolin-values.yaml > /tmp/a.yaml
helm template pangolin charts/pangolin -f ../../argo/environments/staging/pangolin-values.yaml > /tmp/b.yaml
diff /tmp/a.yaml /tmp/b.yaml && echo "stable"
grep -c '^kind: Secret$' /tmp/a.yaml   # must be 0
```

## B4 — Traefik Prometheus metrics exposure in single mode

**File patched:** `templates/deployment-single.yaml` (the Traefik container block).

By default in `deployment.mode=single`, Traefik runs with `--ping=true` on port 8085 but does not
enable Prometheus metrics. To support Grafana dashboard observability (such as Grafana dashboards
`17347` and `24593`) via Prometheus scraping without cluster-wide Traefik CRDs, the single-mode
Traefik container args were patched to enable Prometheus metrics on the `traefik` entrypoint (:8085)
with routers, services, and entrypoints label enrichment:

```
- --metrics.prometheus=true
- --metrics.prometheus.entrypoint=traefik
- --metrics.prometheus.addserviceslabels=true
- --metrics.prometheus.addentrypointslabels=true
- --metrics.prometheus.addrouterslabels=true
```

In addition, containerPort `8085` was given `name: metrics` instead of `admin`, matching Prometheus
pod-scraping conventions, and `--accesslog.format=json` was added to output structured JSON access logs
for Loki parsing (required by Grafana dashboard 24593).

## B3 — resolved by `deployment.mode: single`, not by a further patch

Compose's local stack runs Traefik with `network_mode: service:gerbil` specifically so Traefik can
route into the WireGuard subnet toward a paired device — it needs to share gerbil's network
namespace. The equivalent on Kubernetes is **not** a patch: `deployment.mode: single` (as opposed to
the chart's default `multi`) already puts pangolin, gerbil, and traefik as three containers in *one*
Pod (`templates/deployment-single.yaml`), which share a network namespace natively, no
`network_mode` hack required. Confirmed by reading `deployment-single.yaml` directly: gerbil's own
args talk to Pangolin over `127.0.0.1`, and Traefik's B1 patch above does the same — that pattern
only works because they're in the same Pod.

Cost, stated plainly (not hidden by the fact that this "just works"): one Pod means a Traefik crash
restarts the whole Pod's container set only in the sense that kubelet restarts *that* container
independently (Kubernetes restarts containers individually within a Pod, not the whole Pod, on a
non-zero exit) — but PSA `enforce: privileged` (required for gerbil's `NET_ADMIN`) then applies to
every container in that Pod, not just gerbil. See "Risks" below.

## `pangolin.config.domains.*.cert_resolver` and `pangolin.config.traefik.cert_resolver`: required non-empty, deliberately inert

`_helpers.tpl`'s validation (PANGOLIN-059, PANGOLIN-014) requires both of these to be non-empty
whenever `traefik.enabled=true` — there's no way to configure "no ACME" by leaving them blank, even
though this design terminates TLS at the ALB and runs zero real ACME issuance. Both are set to the
literal string `"none"` in the staging values overlay: a deliberately inert placeholder, not a real
Traefik certificatesResolver name. Two things make this safe rather than merely quiet:

1. **Chart validation forces `traefik.config.letsencryptEmail` non-empty too** (PANGOLIN-014)
   whenever `traefik.enabled=true`, which means Traefik's own args *will* always configure a resolver
   literally named `letsencrypt` (`--certificatesresolvers.letsencrypt.acme.email=...`), regardless of
   whether anything references it. Naming our own fields `"none"` instead of `"letsencrypt"` means
   nothing in this config points at the one resolver that does exist — an unresolvable resolver name
   on a per-device router fails safe in Traefik (falls back to its own default TLS store) rather than
   triggering a real ACME attempt against a resolver that's actually configured and reachable.
2. **Confirmed empirically, not assumed:** whether a per-device router's TLS block references
   `cert_resolver` at all is decided by Pangolin's own server code, not this Helm chart —
   `getTraefikConfig.ts:1128` (the real `fosrl/pangolin` server, version 1.23.0 — the exact version
   pinned via `images.pangolin.tag` in the staging overlay) emits a bare `tls: {}` for every generated
   router, with no `certResolver` reference at all, confirmed during CUR-1266's local Compose
   bring-up against a live running instance. The Helm chart's config schema requiring a non-empty
   string doesn't mean Pangolin's runtime behavior uses it for anything on this version.

**Not independently re-verified against this specific chart+values combination with a live 1.23.0
instance** — only against the local Compose stack's own config shape. Re-run the local Phase 4
end-to-end test's redirect-loop / router-config checks (see the plan's "Verification" section)
against a real staging sync before trusting this for anything beyond a smoke test.

## `gerbil.startupMode: delayed` does nothing under `deployment.mode: single`

The chart's README documents `startupMode: delayed` as rendering Gerbil's resources but holding "the
**multi-mode** Gerbil Deployment" at `replicas: 0` until switched back to `normal` — read literally,
and confirmed by grepping the actual mechanism: the `if eq $startupMode "delayed" { $replicas = 0 }`
logic lives *only* in `templates/deployment-gerbil.yaml`, the `mode=multi` template. `templates/
deployment-single.yaml` — what `mode: single` actually renders — never references `startupMode` at
all. Setting it to `delayed` in our values overlay would be a complete, silent no-op: the whole
combined Pod still starts at `pangolin.replicaCount` immediately either way.

The staging values overlay leaves `gerbil.startupMode` at its default (`normal`) and documents the
consequence instead of chasing a nonexistent mitigation: a fresh Pangolin has no exit node until the
bootstrap runbook creates the org, so the gerbil *container* (not the whole Pod — Kubernetes restarts
containers individually, and pangolin/traefik keep running) will show a real `CrashLoopBackOff`
between first sync and bootstrap completion. This self-heals via Kubernetes' own restart backoff the
moment gerbil's `--remoteConfig` call starts succeeding — no flip-a-flag follow-up PR needed, unlike
what an earlier draft of this design assumed before the mechanism was actually read.

## Why `standalone`, not `controller`

The chart's `deployment.type: controller` mode is the upstream-tested path (installs a dedicated
`pangolin-kube-controller` that programs Traefik via real `IngressRoute`/`Middleware` CRDs) but
requires a cluster-wide Traefik installation with its own CRDs — this cluster standardizes on the AWS
Load Balancer Controller and has none of that, and installing a second, cluster-wide ingress
controller is out of scope for onboarding one service. `standalone` (this chart running its own
Traefik, patched per B1 above) keeps the footprint to one namespace.

**Re-checked directly, not assumed: `deployment.installTraefikController`/`traefikController` do not
make `controller` mode self-contained.** Those keys exist in `values.yaml` ("Values passed to the
Traefik dependency chart") but no `traefik` entry exists in `Chart.yaml`'s `dependencies:` and no
`.tgz` for one exists in `charts/pangolin/charts/` — they are unwired stubs in this release. Choosing
`controller` mode would mean separately installing and operating a cluster-wide Traefik ingress
controller ourselves (new CRDs, a new controller pod, a second ingress path parallel to the ALB
Ingress Controller everything else in this fleet uses) — a bigger commitment than B1's patch, not a
smaller one. This is why `standalone` + the patch stays the answer even after explicitly looking for a
zero-patch alternative.

## The values overlay: every line was checked against the chart's own default, not assumed necessary

The overlay originally carried about 40 keys. Diffed line by line against `charts/pangolin/values.yaml`
(not from memory), roughly half turned out to already equal the chart's own default and did nothing —
`database.mode`, `pangolin.replicaCount`, `pangolin.config.flags.disable_signup_without_invite`,
`traefik.config.logLevel`, `networkPolicy.enabled`, `gerbil.persistence.*`, `controller.enabled`, and
more. Removed rather than left in as documentation, on purpose: a line that restates today's default
also pins the fleet to today's default forever, silently, since nobody notices a "redundant" line stop
matching a moved upstream default. Omitting it means a future chart bump's default is what actually
ships, which is the more honest failure mode — a real behavior change from an upstream bump should be
visible in a `helm template` diff, not hidden behind a value we happened to already agree with.

Two real findings came out of that check, not just a smaller file:

- **`networkPolicy.pangolin.externalIngress.integration` defaults to `false`.** A comment in an
  earlier draft of this overlay flagged the risk and then never actually set the override — confirmed
  by reading `templates/networkpolicy.yaml:109` directly: the Integration API's ingress rule (port
  3003) is gated on this key **and** `pangolin.config.flags.enable_integration_api`, both true. Without
  it, the one path Vercel actually calls would have been silently blocked by the chart's own
  NetworkPolicy despite `enable_integration_api: true` being set. Fixed, not just trimmed.
- **Pinning `images.pangolin.tag` explicitly was silently defeating the chart's own postgresql-image
  selection.** `_helpers.tpl:371-384` (`pangolin.image`): when `images.pangolin.tag` is unset **and**
  `database.mode != sqlite`, the chart automatically resolves to the Postgres-capable image
  (`images.pangolinPostgresql`, tag `postgresql-<AppVersion>`) instead of the plain one — a real,
  documented mechanism (`values.yaml:372`: "Used automatically when database.mode is not sqlite unless
  images.pangolin.tag or images.pangolin.digest is set"). The prior overlay's explicit
  `images.pangolin.tag: "1.23.0"` bypassed that entirely and would have deployed the **non-Postgres**
  pangolin image against the CNPG backend this overlay runs. Dropping the override (in favor of the
  chart's own stock version, per the decision below) fixed this as a side effect — confirmed by
  re-rendering and diffing: the image changed from `fosrl/pangolin:1.23.0` to
  `fosrl/pangolin:postgresql-1.18.3`.

**Decision: run the chart's stock `pangolin`/`traefik` image versions (1.18.3 / v3.6.15), not the
1.23.0 / v3.7 that CUR-1266's local Compose stack validated.** Staging doesn't need the bleeding edge,
and stock is one fewer thing to re-verify on every upstream chart bump. This does reopen the "5 minors
of appVersion drift" risk from the "Upstream chart" section of the companion plan — the `ssl: true`
forcing and `P-Access-Token` header behavior this feature depends on were only confirmed live at
1.23.0. Treat the first real sync's end-to-end pairing test as the check that closes this, not
something to assume passes because it worked locally at a different version.

**`images.gerbil.tag` is the one image kept as an explicit override**, pinned to `"1.3.1"` — which
happens to equal the chart's own current default, but written out on purpose rather than left implicit.
Gerbil holds every paired device's WireGuard state; its version should never silently move under an
unrelated chart bump the way an omitted default would. `"latest"` (what the overlay carried before this
pass, to match local dev's `fosrl/gerbil:latest`) was dropped for the same reason applied more broadly:
it isn't a version, it's an unpinned floor that means a different image on every re-pull.
## B4 — External PostgreSQL connection string via ExternalSecret

**File added:** `templates/externalsecret-database.currentai.yaml`.

When running Pangolin with an external AWS RDS database (`database.mode: external`), Pangolin expects a single
secret with key `connectionString` (or `POSTGRES_CONNECTION_STRING` env var). Sourcing RDS connection credentials
directly from AWS Secrets Manager using the existing shared staging credentials (`managedSecretsName: staging/aichat/open-webui/managed-secrets`,
`dbPasswordArn: staging/aichat/database/password`) requires extracting `DB_HOST`, `DB_USER`, and `DB_PASSWORD` and assembling
them into `postgresql://<user>:<password>@<host>:5432/<database>?sslmode=require`.

`templates/externalsecret-database.currentai.yaml` provides this via the `aws-secretsmanager` ClusterSecretStore, identical
to how `charts/litellm/templates/secrets.yaml` connects to the shared RDS instance. It is gated under
`currentai.databaseExternalSecret.enabled`.

## B5 — Gerbil SNI proxy port collision with Traefik in `deployment.mode: single`

**Files patched:** `templates/deployment-single.yaml`, `templates/deployment-gerbil.yaml`, `values.yaml`.

In `deployment.mode: single`, pangolin, traefik, and gerbil share the same pod network namespace. Traefik binds `:8443` for its HTTPS entrypoint (`--entrypoints.websecure.address=:8443`). Gerbil's default `--sni-port` is also `8443`, causing Gerbil to immediately fail on startup with:
`FATAL: Failed to start proxy: failed to listen on port 8443: listen tcp :8443: bind: address already in use`.

The upstream chart's deployment templates did not pass `--sni-port` in gerbil's default CLI arguments, nor did `values.yaml` define `gerbil.ports.sniPort`. We added:
- `gerbil.ports.sniPort: 8444` in `values.yaml`.
- `--sni-port={{ $gerbil.ports.sniPort | default 8444 }}` to the default args block in both `deployment-single.yaml` and `deployment-gerbil.yaml`.

This moves Gerbil's SNI proxy listener to 8444, eliminating the port collision with Traefik.

## B6 — ACME cert sync flag passthrough and external RDS resilience

**Files patched:** `templates/configmap-pangolin.yaml`, `templates/_helpers.tpl`, `templates/deployment-single.yaml`.

1. **`enable_acme_cert_sync` flag passthrough:** Upstream defaults `flags.enable_acme_cert_sync: true` in the Pangolin server image, causing a 5-second polling loop searching for `config/letsencrypt/acme.json` on disk. In environments terminating TLS at the cloud ingress/ALB, this produces endless `acmeCertSync: cannot stat path` warnings. Added passthrough of `enable_acme_cert_sync` in `templates/configmap-pangolin.yaml` so setting `pangolin.config.flags.enable_acme_cert_sync: false` properly disables the loop.
2. **`wait-for-db` for external database with existingSecretName:** Upstream's `pangolin.db.waitHost` helper only returned a host for `cloudnativepg`, `embedded`, or `external.generatedSecret.host`. When connecting to an external database via `database.connection.existingSecretName` (such as AWS RDS), `pangolin.db.waitHost` returned empty, silently disabling the `wait-for-db` init container. Updated `_helpers.tpl` to return `"external"` when `database.connection.existingSecretName` is set, allowing `pg_isready` to verify database readiness before startup. Additionally, sanitized the connection string in the wait script by stripping query parameters (`${POSTGRES_CONNECTION_STRING%%\?*}`) so driver-specific options like `sslmode=no-verify` do not cause `pg_isready` (libpq) to exit with code 3 (invalid option).
3. **Traefik `pollInterval` configurability:** In `templates/deployment-single.yaml`, made `--providers.http.pollInterval` configurable via `traefik.config.pollInterval` (defaulting to `5s`) so values overlays can tune polling frequency to damp connection churn during backend restarts.

## B7 — NetworkPolicy hardening (EKS Auto Mode DNS default, PANGOLIN-067 guard, RDS CIDR scoping)

**Files patched:** `values.yaml`, `values.schema.json`, `templates/networkpolicy.yaml`, `examples/values-controller-external-db.yaml`, `tests/networking_test.yaml`, `README.md`, and `argo/environments/{production,staging}/pangolin-values.yaml`.

1. **Two-peer `networkPolicy.dns.to` default (EKS Auto Mode + standard Kubernetes compatibility):**
   - Updated `values.yaml` (`networkPolicy.dns.to`) and the `$dnsTo` fallback in `templates/networkpolicy.yaml` to include two peers:
     - `namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: kube-system } }` (standard Kubernetes CoreDNS pods)
     - `ipBlock: { cidr: 172.20.0.10/32 }` (EKS Auto Mode node-local CoreDNS)
   - **Rationale:** EKS Auto Mode runs CoreDNS on the node rather than as pods in `kube-system`. With only the `kube-system` selector, `PolicyEndpoint` resolves to 0 endpoints and DNS egress is silently dropped. Including both peers is safe in both environments: an unmatched `namespaceSelector` matches zero pods, and an unused `ipBlock` permits nothing outside that single IP.
   - Updated `values.schema.json` so `networkPolicy.dns.to[]` accepts `ipBlock.cidr`.

2. **Fail-fast `PANGOLIN-067` guard for external DB egress and Sprig `default` fix:**
   - **Empty-egress failure mode:** In `templates/networkpolicy.yaml`, when `networkPolicy.enabled=true`, `database.mode=external`, and `networkPolicy.database.enabled=true` with no `networkPolicy.database.externalCIDRs`, upstream silently omitted any port-5432 egress rule, causing Pangolin to hang or fail to reach the external DB at runtime.
   - **Guard + 3 opt-outs:** `templates/networkpolicy.yaml` now fails fast at render time with `PANGOLIN-067` when `database.mode=external`, `networkPolicy.enabled=true`, and `$allowDatabaseEgress=true` would render no DB egress rule covering the DB port (`networkPolicy.database.port`, default `5432`). Callers can satisfy or opt out of the guard in three ways:
     1. Set `networkPolicy.database.externalCIDRs` (e.g., `examples/values-controller-external-db.yaml` sets `203.0.113.10/32` as a placeholder to replace with the real DB IP).
     2. Supply a custom egress rule via `networkPolicy.extraEgress` or `networkPolicy.pangolin.extraEgress` whose `ports` include the DB port (directly or via an `endPort` range). A non-empty `extraEgress` list alone is **not** sufficient — the guard checks port coverage, not list emptiness, so a `443`-only rule still fails.
     3. Set `networkPolicy.database.enabled=false` to opt out of chart-managed DB egress rules.
   - **Upstream Sprig `(default true ...)` quirk:** Upstream wrote `{{- $allowDatabaseEgress := (default true $npDatabase.enabled) -}}`. In Sprig/Helm templates, `default` treats boolean `false` as empty and returns `true`, making `networkPolicy.database.enabled=false` a silent no-op. Replaced with an explicit `hasKey $npDatabase "enabled"` check so `enabled=false` is honoured.

3. **Environment overlay RDS CIDR scoping and `443` egress rationale:**
   - Narrowed `networkPolicy.database.externalCIDRs` from `/16` VPC-wide CIDRs to the private/RDS subnet CIDRs:

     | Environment | Previous CIDR | Narrowed `networkPolicy.database.externalCIDRs` |
     | --- | --- | --- |
     | Production | `10.1.0.0/16` | `["10.1.128.0/20", "10.1.144.0/20"]` |
     | Staging | `10.0.0.0/16` | `["10.0.128.0/20", "10.0.144.0/20"]` |

   - **Why narrowing is safe:** `terraform/modules/rds/main.tf` allows TCP/5432 ingress on the Aurora security group only from `var.eks_cluster_security_group_id` by SG reference (`sg-04bfc0aa6c9e327d5` <- `sg-090b2e4d24b91c28d` in production), and the production Aurora ENI resolved to `10.1.158.241` (inside `10.1.144.0/20`). Both private-subnet `/20`s are included so multi-AZ Aurora failover / subnet placement stays covered.
   - **Pod-overlap caveat:** Narrowing to the `/20` private subnets is **not** pod-vs-DB network separation — EKS Auto Mode pods draw VPC IPs from the same private subnets (for example, pod IP `10.1.142.117` sits inside `10.1.128.0/20`). The RDS security-group reference is what actually scopes port-5432 access to the cluster.
   - **Why TCP/443 stays `0.0.0.0/0` (`allowExternalEgressHttps: true`):** Traefik fetches the `badger` plugin (`github.com/fosrl/badger`) over HTTPS on cold start when the plugin cache is empty, and GitHub edge CIDRs rotate frequently, making a static IP allowlist brittle.

## CloudNativePG comes bundled, not as a separate Application

An earlier draft of the staging rollout plan (written before this chart was actually fetched and
read) assumed CNPG's operator would need its own ArgoCD Application, referencing the upstream
`cloudnative-pg` chart remotely. That's not how this chart ships it: `Chart.yaml` already declares
`cloudnative-pg` (aliased `cnpg-operator`) and `cluster` (aliased `cnpg-cluster`) as dependencies,
vendored as `.tgz` subcharts right in `charts/pangolin/charts/`, each gated on its own
`<alias>.enabled` flag. Enabling both in the staging values overlay is the entire integration — one
Application, one sync, no multi-source ArgoCD version requirement.

**Before the first sync:** confirm no CNPG operator already exists cluster-wide
(`kubectl get crd clusters.postgresql.cnpg.io`) — the operator subchart installs cluster-scoped CRDs,
a `ClusterRole`, and a `MutatingWebhookConfiguration`/`ValidatingWebhookConfiguration`, which would
collide with an existing installation. If one exists, set `cnpg-operator.enabled: false` and keep
`cnpg-cluster.enabled: true` to create only our own `Cluster` CR against it.

**`ServerSideApply=true` is mandatory, not optional**, on the ArgoCD Application (already set in
`argo/apps/staging/pangolin.yaml`): the largest bundled CRD (`clusters.postgresql.cnpg.io`) renders
to ~253KB, which exceeds `kubectl`'s client-side `last-applied-configuration` annotation limit
(~262KB) once ArgoCD's own tracking metadata is added — confirmed by measuring the actual rendered
CRD document size, not assumed from the CNPG project's own general guidance.

`database.cloudnativepg.cluster.name` (defaults to `pangolin-db`) and `cnpg-cluster.fullnameOverride`
(also defaults to `pangolin-db`) already agree out of the box — chart validation
(`_helpers.tpl`, the `PANGOLIN-CNPG` fail) requires them to match, and neither needed overriding.

**`Prune=false`** is set via `cnpg-cluster.cluster.annotations` (`argocd.argoproj.io/sync-options:
Prune=false`) on the `Cluster` CR specifically — every Application here runs
`prune: true, selfHeal: true`, and pruning the `Cluster` CR cascades to delete its PVCs via CNPG's own
owner references, silently losing every paired device's row. The CNPG-managed PVCs themselves are
created by the operator directly at runtime, not by anything Helm renders, so ArgoCD never tracks or
prunes them independently — the `Cluster` CR is the one resource in this chain Argo can actually see.

## A real, independently-useful bug fix surfaced along the way

`charts/ingress/templates/ingress.yaml`'s `- host: {{ tpl .host $ }}` rendered a wildcard host
(`*.tunnel.stg.aipotluck.org`, needed for the per-device Ingress entry) unquoted — and an unquoted
leading `*` is YAML's alias indicator, not a literal character, so the rendered Ingress manifest
failed to parse (`helm lint`/`helm template` both errored: `did not find expected alphabetic or
numeric character`). This was a pre-existing defect in a shared chart, invisible until a wildcard host
was actually exercised — none of this repo's three existing services use one. Fixed with `| quote`;
verified both the new wildcard entry and the three existing single-host entries render correctly
afterward (existing entries render identically, just always-quoted now instead of situationally).

Same file also gained multi-path support (`paths:` list, each with its own `path`/`pathType`/
`targetService`) for the Pangolin dashboard host, which needs `/api/v1` routed to Pangolin's `external`
port (3000) and everything else routed to its `next` port (3002) — confirmed against
`templates/ingressroute-dashboard.yaml`'s own controller-mode routing split, the one place upstream
documents which port serves what. Backwards compatible: an entry with no `paths` key falls back to
the original single `targetService` → `path: /` behavior, unchanged.

## Known pre-existing chart-internal test failures (not ours, not fixed)

`helm unittest charts/pangolin` shows 5 failing assertions across `tests/database_test.yaml` and
`tests/default_test.yaml`, all the same root cause: those fixtures assert
`docker.io/fosrl/pangolin:1.18.2`, but `values.yaml`'s own default `images.pangolin.tag` is `1.18.3`
— an upstream test/values inconsistency in the tagged `0.1.0-alpha.1` release itself, unrelated to
anything in this directory. Moot for our deployment either way, since `images.pangolin.tag` is
overridden to `1.23.0` in the staging values overlay regardless of the chart's own default.

## Verification run against this vendored+patched copy

```bash
helm lint charts/pangolin -f argo/environments/staging/pangolin-values.yaml
helm unittest charts/pangolin        # 403 tests, 398 pass; 5 pre-existing failures above
helm template pangolin charts/pangolin -f argo/environments/staging/pangolin-values.yaml
```

All three pass/render clean as of this patch. No `kubectl`, no valid AWS credentials were available
in the environment this was written in — everything above is local (`helm lint`/`template`/
`unittest`) verification only. See the plan document's "Verification" section for the cluster-access
checklist this hands off to whoever applies it.
