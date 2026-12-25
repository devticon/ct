# devticon-ct-resources

Shared [Cloudticon `ct`](https://github.com/cloudticon/ct) factories for Devticon
projects. Built on top of `cloudticon/k8s-factories` and `cloudticon/k8s` with
Devticon-specific defaults: Istio `default/default` gateway, cert-manager
issuers, `prometheus-kube-prometheus` ServiceMonitor release label.

## Usage

```ts
import {
  // Core
  workload, expose, postgres, infisicalSecrets,
  // Custom resources (apps.cloudticon.com/v1alpha1)
  app, hasura, projectSecrets,
  // Networking
  customGateway, singleHostRoute, route,
  // Workloads
  dbMigrationJob,
  // Observability
  prometheusServiceMonitor, grafanaDashboards, otelEnv, observability,
  // References for env and volumes
  env, vol,
} from "github.com/devticon/ct@master";
```

## Library versions

| Package | Version |
|---|---|
| `github.com/cloudticon/k8s` | `v1.36.2` |
| `github.com/cloudticon/k8s-factories` | `v1.1.0` |

A render loads one version of a package. If your `main.ct` imports
`cloudticon/k8s` or `cloudticon/k8s-factories` itself, import these tags; a
branch such as `@master` next to a tag ends with `version-conflict`.

## Conventions

- **Every factory accepts `enabled?: boolean`** (default `true`). When `false`,
  the factory emits nothing and returns a stub handle (e.g. `postgres().envUrl()`
  returns `undefined`, `workload().url()` returns `undefined`, `observability().env`
  is `{}`). Lets you skip `if (Values.X.enabled) { ... }` wrapping. The options are
  checked either way.
- **`workload({ env })` drops `undefined`, `null` and `false` values** before emitting.
  No more `...(Values.foo.enabled && { FOO_URL: ... })` conditional spreads —
  write `FOO_URL: Values.foo.enabled ? "..." : undefined` (or `redis.url("redis")`
  which returns `undefined` when redis is disabled).
- **Bundles over à la carte**: prefer `postgres({ migration })`,
  `observability({ serviceMonitor, dashboards })`, `route({ customGateway })`
  over composing the lower-level factories by hand. The lower-level factories
  remain exported for unusual cases.

## Unknown options

A factory takes only the options listed below. An option it does not know, a
missing required one or a value of the wrong type stops the render, with the path
of the option and the place of the call (the lines of the stack trace inside the
libraries are left out here):

```ts
import { workload } from "github.com/devticon/ct@master";

workload({ name: "api", image: "api:1", port: 3000, probes: { livenes: false } });
```

```text
Error: main.ct:3:9: probes.livenes: unknown field "livenes" [invalid-input]
    at main.ct:3:9
  hint: did you mean "liveness"?
```

What is inside the fields of a custom resource (`postgres({ storage: ... })`,
`app`, `hasura`, `projectSecrets`) is checked by ct against the schema of the CRD.
`ct explain github.com/devticon/ct@master workload` prints the options in a terminal.

## Factories

`enabled` (boolean, default `true`) is left out of the tables: every factory has it.

### `workload` — `workload.ct`

Deployment + Service for any pod (web app, cache, worker, sidecar), built on
`app.web` of k8s-factories. Returns `{ name, port, service, url(scheme?) }`; `url` is
the in-cluster address made of the `name` and `port` options. `service` is
`{ name, port }` of the rendered Service, with its first port: the routes of
`expose` go there, also when `serviceOverrides` changes the name or the ports.

> `webApp` is kept as a `@deprecated` alias for `workload` — migrate when you
> next touch `main.ct`. Internally identical.

| Option | Type | Default |
|---|---|---|
| `name` | string | required |
| `image` | string | required |
| `port` | number | required; container and Service port, unnamed |
| `replicas` | number | `2` |
| `command`, `args` | string[] | — |
| `tty` | boolean | `false` |
| `env` | map of string, number, boolean, `env.secret(name, key)`, `env.configMap(name, key)` | — |
| `volumes` | map of mount path → `vol.*` or the name of an existing claim | — |
| `resources` | `"small"`, `"medium"`, `"large"` or `{ requests, limits }` | `"medium"` |
| `probes` | `false`, path, or an object (below) | `"/health"` |
| `hpa` | `{ min, max, cpu?, memory? }`, targets in % | — |
| `labels` | map; on the pods and the Service | `{ app: name }` is always there |
| `annotations` | map; on the Deployment and the pods | — |
| `imagePullSecrets` | string[] | — |
| `serviceType` | `"ClusterIP"`, `"NodePort"`, `"LoadBalancer"` | the Kubernetes default (ClusterIP) |
| `expose` | the options of [`expose`](#expose--exposect) without `name` and `routes`, plus `routePrefix` (default `"/"`) | — |
| `deploymentOverrides`, `serviceOverrides` | object merged into the Deployment / Service | — |

Resource presets (requests → limits):

| Preset | CPU | Memory |
|---|---|---|
| `small` | 50m → 200m | 64Mi → 128Mi |
| `medium` | 100m → 500m | 128Mi → 256Mi |
| `large` | 200m → 1000m | 256Mi → 512Mi |

`probes` as an object. A probe that is an object takes `path`, `port`,
`initialDelaySeconds`, `periodSeconds`, `timeoutSeconds`, `failureThreshold`:

| Option | Type | Default |
|---|---|---|
| `path` | string | — ; with it liveness and readiness are on |
| `port` | number | `port` of the workload |
| `liveness` | `false` or a probe | delay 15 s, every 20 s |
| `readiness` | `false` or a probe | delay 5 s, every 10 s |
| `startup` | `false` or a probe | off; as an object: every 2 s, 30 failures |

Volumes:

| Call | Volume |
|---|---|
| `vol.pvc({ size, storageClass?, accessMode? })` | creates the claim `<name>-<mount path>`; `accessMode` defaults to `ReadWriteOnce` |
| `vol.emptyDir({ sizeLimit? })` | `emptyDir` |
| `vol.configMap(name)`, `vol.secret(name)` | the ConfigMap or Secret as files |

The name of a volume in the pod is its mount path in lower case, with `-` in place
of anything but letters and digits. Two paths that give the same name, such as
`/app/a.json` and `/app/a-json`, are an error.

Overrides take the fields of `spec` at the top level, next to `labels` and
`annotations`. They merge deeply: objects key by key, lists of named items (such
as `containers`) by `name`, other lists are replaced, and `null` removes a field.
`strategy` and the `ports` of the Service are replaced as a whole.

```ts
import { env, vol, workload } from "github.com/devticon/ct@master";

workload({
  name: "worker",
  image: "worker:1",
  port: 3000,
  replicas: 1,
  resources: "small",
  probes: { path: "/ready", startup: { failureThreshold: 60 } },
  env: { TOKEN: env.secret("worker", "token"), LOG_LEVEL: "info" },
  volumes: { "/data": vol.pvc({ size: "5Gi" }), "/tmp": vol.emptyDir() },
  deploymentOverrides: { strategy: { type: "Recreate" } },
});
```

### `expose` — `expose.ct`

Routes a host to workloads: an Istio `VirtualService` (default) or an `Ingress`.

| Option | Type | Default |
|---|---|---|
| `type` | `"istio"`, `"ingress"` | `"istio"` |
| `name` | string | required |
| `host` | string | required |
| `routes` | list of `{ prefix, destination }`; `false`, `null` and `undefined` items are left out | required |
| `gateway` | string, `istio` only | `"default/default"` |
| `tls` | object, by type (below) | — |
| `ingressClassName` | string, `ingress` only | the default class of the cluster |
| `annotations` | map, `ingress` only | — |

`destination` is what `workload()` returns, or a Service manifest. The route goes to
the first port of the Service, not to the container port.

`tls` of `istio`. By default nothing is created: the shared `default/default`
gateway already has its certificate.

| Option | Type | Default |
|---|---|---|
| `issuer` | string (`ClusterIssuer`) | `"letsencrypt-prod"` |
| `createCertificate` | boolean; a `Certificate` in `istio-system` | `false` |
| `createGateway` | boolean; a `Gateway` called `name` for this host, unless `gateway` is set | `false` |
| `secretName` | string | `<name>-tls` |
| `certificateName` | string | `<name>-cert` |

`tls` of `ingress` is `{ secretName }`. Without it the Ingress still lists the host
under `tls`, and the controller serves its default certificate.

> The default issuer differs: `expose` uses `letsencrypt-prod`, `customGateway`
> (and `route({ customGateway })`) uses `letsencrypt-cf-prod`, because its
> certificate covers a wildcard and that needs DNS-01.

```ts
import { expose, workload } from "github.com/devticon/ct@master";

const api = workload({ name: "api", image: "api:1", port: 3000 });
const web = workload({ name: "web", image: "web:1", port: 8080, probes: "/" });

expose({
  name: "shop",
  host: "shop.example.com",
  routes: [
    { prefix: "/api", destination: api },
    { prefix: "/", destination: web },
  ],
});
```

### `postgres` — `postgres.ct`

`Postgres` CR (a CNPG cluster). `postgres(...).envUrl()` returns a `DATABASE_URL`
secret-ref for `workload().env`.

| Option | Type | Default |
|---|---|---|
| `name` | string | required |
| `secret` | string; Secret with the connection data | `"db"` |
| `migration` | the options of [`dbMigrationJob`](#dbmigrationjob--migrationct) without `dbSecret`; `name` defaults to `<name>-db-migrate` | — |
| `instances`, `storage`, `backup`, `resources`, `monitoring`, `postgresql`, `recovery`, `import`, `affinity`, `postInitSql`, `tablespaces`, `useDevticonImage`, `walStorage` | fields of the CRD (`apps-cloudticon-com/v1alpha1.ts`) | set by the operator |
| `namespace`, `labels`, `annotations` | metadata | — |

### `infisicalSecrets` — `secrets.ct`

`ProjectSecrets` CR.

| Option | Type | Default |
|---|---|---|
| `project` | string | required |
| `env` | string | required |
| `name` | string | `"main"` |
| `namespace`, `labels`, `annotations` | metadata | — |

### `app`, `hasura`, `projectSecrets` — `apps-cloudticon-com/v1alpha1.ts`

Generated from the CRDs of `apps.cloudticon.com/v1alpha1`; the fields are those of the CRD.
They have no `enabled`.

### `route` — `gateway.ct`

Bundle: `singleHostRoute` + optional dedicated `customGateway`, attached
alongside `default/default`.

| Option | Type | Default |
|---|---|---|
| `name` | string | required |
| `host` | string | required |
| `serviceHost` | string | required |
| `servicePort` | number | required |
| `customGateway` | `false` or `{ httpsRedirect, issuer?, selector? }` | `false` |
| `gateways` | string[]; replaces the whole list | `["default/default"]`, plus `"custom"` with `customGateway` |

### `singleHostRoute` — `gateway.ct`

`VirtualService` routing all `/` traffic to one Service. Used internally by
`route()`. Takes the options of `route`, except that `customGateway` is a boolean
(default `false`): it only adds the gateway `"custom"` to the list.

### `customGateway` — `gateway.ct`

Istio `Gateway` called `custom` + cert-manager `Certificate` for the host and its
wildcard, for projects that need a dedicated gateway alongside `default/default`.
Used internally by `route()` — call directly only for advanced cases.

| Option | Type | Default |
|---|---|---|
| `host` | string | required |
| `httpsRedirect` | boolean | required |
| `issuer` | string (`ClusterIssuer`) | `"letsencrypt-cf-prod"` (DNS-01 with Cloudflare) |
| `selector` | map; labels of the gateway pods | `{ app: "istio-gateway" }` |

- Generates cert in `istio-system` namespace, secret named after host.
- Sync wave `-100` on the gateway so it comes up before workloads.

### `dbMigrationJob` — `migration.ct`

Job for DB migrations. Prefer `postgres({ migration: { ... } })` over calling
this directly — the bundle wires `dbSecret` from the postgres `secret`.

| Option | Type | Default |
|---|---|---|
| `name` | string | required |
| `image` | string; full reference with the tag | required |
| `tag` | string | required |
| `command` | string[] | required |
| `imagePullSecrets` | string[] | `[]` |
| `dbSecret` | `{ name, key }` | `{ name: "db", key: "endpoint" }` |
| `env` | list of `{ name, value?, valueFrom? }` or `{ name, ...env.secret(name, key) }`; replaces the default | `DATABASE_URL` from `dbSecret` |
| `backoffLimit` | number | `3` |
| `activeDeadlineSeconds` | number | `120` |
| `ttlSecondsAfterFinished` | number | `300` |

Helm `post-install`/`post-upgrade` hooks have no `ct` equivalent. This factory
re-runs the migration on image change by suffixing the Job name with the short
tag (first 12 chars). Old completed Jobs are GC'd by `ttlSecondsAfterFinished`.

### `observability` — `observability.ct`

Bundle: OTEL env block + `ServiceMonitor` + `GrafanaDashboards`. Returns
`{ env }` — spread into `workload().env`.

| Option | Type | Default |
|---|---|---|
| the options of [`otelEnv`](#otelenv--observabilityct) |  |  |
| `app` | string; name and label of the resources | `serviceName` |
| `serviceMonitor` | the options of [`prometheusServiceMonitor`](#prometheusservicemonitor--observabilityct); `name` and `appLabel` default to `app` | — |
| `dashboards` | the options of [`grafanaDashboards`](#grafanadashboards--observabilityct), with the list under `entries`; `app` defaults to `app` | — |

`serviceMonitor` and `dashboards` each have their own `enabled` toggle.

```ts
import { observability, workload } from "github.com/devticon/ct@master";

const obs = observability({
  enabled: Values.observability.enabled,
  serviceName: "api",
  endpoint: "http://tempo.monitoring.svc.cluster.local:4317",
  serviceVersion: Values.image.tag,
  deploymentEnv: "production",
  serviceMonitor: { port: "http" },
  dashboards: { instanceLabel: "grafana", entries: [{ id: "main", json: { title: "API" } }] },
});
workload({
  name: "api",
  image: "api:1",
  port: 3000,
  serviceOverrides: { ports: [{ name: "http", port: 3000 }] },
  env: { ...obs.env },
});
```

### `otelEnv` — `observability.ct`

Lower-level. Returns the `OTEL_*` env block as `Record<string, string>`. Use
`observability(...)` instead unless you only need OTEL env without monitors.

| Option | Type | Default |
|---|---|---|
| `serviceName` | string | required |
| `endpoint` | string | required |
| `serviceVersion` | string | required |
| `deploymentEnv` | string | required |
| `protocol` | `"grpc"`, `"http/protobuf"` | `"grpc"` |
| `tracesSampler`, `tracesSamplerArg` | string | — |
| `resourceAttributes` | string, `a=b,c=d`; added after `deployment.environment` | — |
| `grafanaTempoBaseUrl` | string | — |

### `prometheusServiceMonitor` — `observability.ct`

Lower-level. Scrapes a named port of a Service. The Service of `workload()` has an
unnamed port: name it with `serviceOverrides`, as in the example above.

| Option | Type | Default |
|---|---|---|
| `name` | string | required |
| `appLabel` | string; `app` label of the Service | required |
| `port` | string; name of the Service port | required |
| `path` | string | `"/metrics"` |
| `interval` | string | `"30s"` |
| `scrapeTimeout` | string | `"10s"` |
| `honorLabels` | boolean | `false` |
| `release` | string | `"prometheus-kube-prometheus"` |

### `grafanaDashboards` — `observability.ct`

Lower-level. One `GrafanaDashboard` CR per entry.

| Option | Type | Default |
|---|---|---|
| `app` | string | required |
| `instanceLabel` | string; `dashboards` label of the Grafana CR | required |
| `dashboards` | list of `{ id, json }` | required |
| `resyncPeriod` | string | `"5m"` |
| `allowCrossNamespaceImport` | boolean | `true` (Grafana CR lives in `monitoring`, dashboards ship in the project namespace) |

## Example — full project setup

```ts
import {
  infisicalSecrets,
  observability,
  postgres,
  route,
  workload,
} from "github.com/devticon/ct@master";

import dashboardJson from "./dashboards/main.json";

const APP = "myapp";
const PORT = 3000;
const fullImage = () => `${Values.image.name}:${Values.image.tag}`;

infisicalSecrets({
  enabled: Values.projectSecrets.enabled,
  name: "secrets",
  project: Values.projectSecrets.project,
  env: Values.secretEnv,
});

const db = postgres({
  name: "postgres",
  instances: Values.postgres.instances,
  migration: {
    enabled: Values.migration.enabled,
    image: fullImage(),
    tag: Values.image.tag,
    command: ["npm", "run", "db:migrate"],
    imagePullSecrets: Values.imagePullSecrets,
  },
});

const redis = workload({
  enabled: Values.redis.enabled,
  name: `${APP}-redis`,
  image: "redis:7-alpine",
  port: 6379,
  probes: false,
});

const obs = observability({
  enabled: Values.observability.enabled,
  serviceName: APP,
  endpoint: "http://tempo.monitoring.svc.cluster.local:4317",
  serviceVersion: Values.image.tag,
  deploymentEnv: "production",
  serviceMonitor: { port: "http" },
  dashboards: { instanceLabel: "grafana", entries: [{ id: "main", json: dashboardJson }] },
});

workload({
  name: APP,
  image: fullImage(),
  port: PORT,
  // The port of the Service has no name by default; the ServiceMonitor needs one.
  serviceOverrides: { ports: [{ name: "http", port: PORT }] },
  env: {
    DATABASE_URL: db.envUrl(),
    REDIS_URL: redis.url("redis"),  // undefined when redis disabled — dropped
    ...obs.env,
  },
});

route({
  name: APP,
  host: Values.host,
  serviceHost: APP,
  servicePort: PORT,
  customGateway: Values.customGateway ? { httpsRedirect: true } : false,
});
```

## Tests

`test/run.sh` renders every `test/cases/*/main.ct` with ct and compares the output
with `expected.yaml`, or checks that the render fails with every line of
`expected-error.txt`. It also renders every `ts` block of this README with the
values of `test/readme`; a block followed by a `text` block must fail with that
output. `UPDATE=1 test/run.sh` rewrites the `expected.yaml` files. Needs `ct` on
PATH, and network when your package cache does not have the libraries; the cache
itself stays as it is.

## Adding a new factory

1. Create `<name>.ct` exporting your factory: `factory(z.object({ ... }), fn)` from
   `input.ct`, which is `defineFactory` of `cloudticon/k8s` plus a copy of the input
   that is safe to read when it comes from `Values`. The schema lists every option;
   `.describe()` what the name does not say. A field that takes a name or an object
   is `typed<T>()`, checked in the body with `checkAt`, before the `enabled` test.
2. Re-export from `index.ct`.
3. Add a case to `test/cases` with the options in use, and an `err-*` case with a
   misspelled option for the factory and for each nested object.
4. Add the factory and the table of its options to this README, and run `test/run.sh`.
5. Commit + push to `master`.
6. Consumer projects keep the copy from their package cache: run `ct template`
   with `--no-cache`, or `ct lock --update` when the project has a `ct.lock`.

### Style guide

- One file per domain concern (e.g. `gateway.ct`, `observability.ct`).
- Factories accept a single options object with `enabled?: boolean` at top
  level. Optional fields are `.optional()` in the schema and default via `??`
  inside the body: the schema only checks, it fills nothing in.
- Types come from the schema with `Infer`; do not write the same fields twice.
- When disabled, return a stub handle of the same shape (`envUrl()` / `url()`
  return `undefined`, env-bundles return `{ env: {} }`) so callers don't need
  optional chaining.
- Export factory functions as named `const` — match existing files.
- Add a short JSDoc-style comment above each factory explaining the **why**
  behind defaults, not the what (the type signature already says what).
- Keep factories thin — they should hide one Devticon convention (e.g. "we
  always use `letsencrypt-prod`") rather than re-implement the underlying
  Kubernetes resource.
