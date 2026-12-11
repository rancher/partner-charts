# CN-RWX subchart (`nutanix-core-files-cluster-operator`)

This chart deploys the **CN-RWX** stack that backs RWX (ReadWriteMany) volumes for
the Nutanix CSI driver:

- the **CN RWX operator** (Deployment + RBAC + gRPC/metrics Services),
- the **`FileServer`** CustomResourceDefinition (`fileservers.nutanix.com`),
- an optional **`FileServer`** custom resource that the operator reconciles into
  the CN-RWX (files) pods,
- a **PriorityClass** for the files pods.

It is a **conditional subchart** of the parent `nutanix-csi-storage` chart and is
enabled/disabled from there (see the parent chart's README for the end-user flow).

## Values

| Key | Description | Default |
|-----|-------------|---------|
| `operator.replicas` | Operator replica count (HA, leader-elected). | `2` |
| `imagePullPolicy` | Shared pull policy for operator, files pods, and CRD hook Jobs. | `IfNotPresent` |
| `imagePullSecrets` | Shared pull secrets. Parent must set these under `volumeRWXSupport` (top-level CSI pull secrets are not passed into subcharts). | `[]` |
| `fileserver.name` | `FileServer` CR name. | `cn-rwx` |
| `fileserver.spec.instances` | Number of CN-RWX (files) pods to deploy. | `1` |
| `fileserver.spec.cpu` | CPU request per files pod (e.g. `"500m"`, `"1"`). | `"1"` |
| `fileserver.spec.memory` | Memory request per files pod (e.g. `"512Mi"`, `"3.5Gi"`). | `"3.5Gi"` |
| `fileserver.spec.cacheSize` | Blockstore cache size per files pod (e.g. `"10Gi"`). | unset |
| `fileserver.spec.pvLimit` | Max PVs served per files pod instance. | `16` |
| `fileserver.spec.guaranteedQos` | When `true`, files pod CPU/memory requests are set equal to limits (Guaranteed QoS). | `false` |
| `fileserver.spec.nodeAffinity` | Global node scheduling. Node name (`worker-node-1`) or label selector (`node-role=storage,zone=us-east`). | unset |
| `fileserver.spec.overrides` | Per-instance overrides keyed by pod name. Each entry may set `cpu`, `memory`, `cacheSize`, `pvLimit`, `guaranteedQos`, `nodeAffinity`. | unset |

When consumed from the parent chart these are supplied **directly** under the
`volumeRWXSupport` alias (e.g. `volumeRWXSupport.fileserver.spec.instances`,
`volumeRWXSupport.operator.replicas`). The older nested
`volumeRWXSupport.values.*` form has been removed — set keys flat under
`volumeRWXSupport.*`.

All namespaced resources are created in `.Release.Namespace`.

## CRD lifecycle

Helm's native CRD handling (the `crds/` directory) only **installs** a CRD and
never updates or deletes it. This chart therefore complements it with internal
hook Jobs. Pull secrets and pull policy for the Jobs are `imagePullSecrets` / `imagePullPolicy`.

- **Install** — `crds/nutanix.com_fileservers.yaml` is applied by Helm (only when
  the subchart is enabled). The `pre-install` hook also applies it, so the CRD is
  `Established` before the `FileServer` CR is created.
- **Upgrade** — Helm never updates a `crds/`-based CRD. `crd-upgrade-hook.yaml`
  renders a ConfigMap from the **same** `crds/nutanix.com_fileservers.yaml` (via
  `.Files.Get`, no duplication) and a `pre-install,pre-upgrade` Job that runs
  `kubectl apply` on it, so schema changes land automatically.
  *Manual fallback:* `kubectl apply -f crds/nutanix.com_fileservers.yaml`.
- **Uninstall** — `crd-delete-hooks.yaml` provides a `pre-delete` Job that
  deletes `FileServer` CRs while the operator is still running and waits for the
  operator's finalizer path to drain Files pods (strips finalizers / force-deletes
  leftover pods only if that wait times out), and a `post-delete` Job that sweeps
  leftover CRs, deletes the `fileservers.nutanix.com` CRD, and cleans up hook RBAC.

`crd-hook-rbac.yaml` provisions a ServiceAccount + ClusterRole + ClusterRoleBinding
(scoped to `customresourcedefinitions`, `fileservers`, and `pods`) used by all of
the hook Jobs; it is created early in each phase and removed by the post-delete Job.

> **Note:** The CN-RWX operator, CN-RWX pod, and CRD hook Job image references are managed by the chart and are not intended to be configured by users.
