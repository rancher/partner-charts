# alchemistudio-operator

Helm chart for the AlchemiStudio operator 1.4.0 (chart version 1.4.1). SUSE Rancher / AI Factory channel.

## What it installs

- Three cluster-wide CRDs (`platforms`, `platformrepairs`, `edges` in `operator.alchemistudio.io`), in `crds/`.
- One operator Deployment, its ServiceAccount, RBAC and the `config-api` Service, in the release namespace.
- The activation step (sub-chart `alchemi-activation`): a registry pull secret and, for customers, the license secret.

Cluster-scoped names (`alchemi-operator-manager`, `alchemi-compute-api-backup`) are fixed because the operator binds them by name. Install this chart **once per cluster**, **before** any `alchemistudio-platform` instance. A second install fails with a message if another release already owns the ClusterRole (checked against the live cluster, so not under `helm template`).

The operator namespace must be `alchemistudio-operator` (Rancher and Fleet create it). To use another namespace, also set `activation.pullSecret.namespaces` and `activation.licenseSecret.namespace` to it.

## Activation: give exactly one

File mode (a customer activation file from AlchemiStudio):

    helm install alchemistudio-operator ./alchemistudio-operator -n alchemistudio-operator --create-namespace \
      --wait --set-file activation.activation=./alchemi-activation.yaml

Trial mode (no file; a hook Job asks the activation service for a trial for this cluster):

    helm install alchemistudio-operator ./alchemistudio-operator -n alchemistudio-operator --create-namespace \
      --wait --set activation.request.email=you@company.com --set activation.request.domain=app.example.com

If neither is given the install fails with "nothing to do: set activation ... or request.email". (That message comes from the sub-chart and names its own keys; in this chart they are `activation.activation` and `activation.request.email`.) Nothing secret is stored in this chart.

### What a trial gives you

- **15 days.** The activation service answers at once with a registry pull token (valid until the trial end plus 3 days) and a signed trial license. Images are pulled straight from `alchemiacr.azurecr.io`; nothing is copied.
- **Re-running** the install on the same cluster keeps the stored activation (`Secret alchemi-activation`). The service answers a second request for the same cluster with "exists" and **no file**: if that Secret was deleted, the install stops with a clear message; install with the activation file from the email instead (`--set-file activation.activation=...`).
- **At the end of the trial** the apps keep running and keep their data; contact sales (support@alchemistudio.ai) to convert. Paid conversion arrives in the next version.
- A **paid** activation file installs exactly as before.

## Main values

| Value | Default | Meaning |
|---|---|---|
| `image.registry` / `image.repository` / `image.tag` | `alchemiacr.azurecr.io` / `alchemi-operator` / `1.4.0` | Operator image |
| `image.digest` | the 1.4.0 digest, see `values.yaml` | Pins the exact image (tag@digest). Set `""` for a mirror whose digests differ. |
| `pullSecretName` | `acr-pull-secret` | Pull secret written by activation |
| `configApi.tokenSecretName` | `alchemi-operator-config` | Optional Secret with `OPERATOR_CONFIG_API_TOKEN` |
| `edgeController.enabled` | `true` | Runs the nginx edge controller (`--enable-edge-controller`). The platform chart's gateway needs it. Set `false` only when every platform on the cluster uses its own external gateway. |
| `dnsAlias.enabled` / `dnsAlias.target` | `auto` / `""` | Adds Service `kube-system/kube-dns` pointing at the cluster DNS Service, see below |
| `resources`, `nodeSelector`, `tolerations` | upstream resources, empty | Pod placement |

The operator runs with `--alchemistudio-ai-managed=false` and `--enable-edge-controller=<edgeController.enabled>`. It watches every namespace, so each platform's Edge (in its app namespace) is reconciled. Run one operator per cluster.

## Cluster DNS name (RKE2)

The operator's nginx pods (edge, nginx-router, maintenance page) look up DNS through the fixed name `kube-dns.kube-system`. RKE2 calls its DNS Service `rke2-coredns-rke2-coredns`, so those pods crash with "host not found in resolver". The chart then adds a small alias Service `kube-system/kube-dns` that points to the real one.

- `auto` (default): only when there is no `kube-dns` Service yet. Clusters that have one are not touched.
- `true`: always add it. The install stops if another owner already has `kube-dns`.
- `false`: never add it.
- `dnsAlias.target`: the DNS Service name, only needed when the chart cannot find it.

`helm template` cannot see the cluster, so `auto` renders nothing there unless `dnsAlias.target` is set.

## Air-gapped clusters

The trial hook uses the public image `curlimages/curl`. Mirror it and set `activation.hook.image`. Mirror the operator image and set `image.registry` too. If your mirror changes digests, set `image.digest=""`. Never drop `image.tag`: the operator derives the `alchemi-pgutil` image from it, so mirror that image at the same tag.

## Uninstall

`helm uninstall` removes the operator but **keeps the CRDs** (Helm never deletes them). Delete every Platform first, while the operator still runs, so it can clean up. Remove the CRDs by hand only when no Platform is left anywhere in the cluster.
