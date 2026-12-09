# CSI Driver for Dell PowerFlex

## Overview

A Helm chart for deploying the Dell CSI Driver for PowerFlex on Kubernetes.

## Prerequisites

- Kubernetes 1.25+
- Helm 3.x
- Dell PowerFlex array with API access

## Installation

```bash
helm install my-vxflexos ./csi-vxflexos -f values.yaml
```

## NVMe-CLI Binary Path

Use `nvmeCliPath` when nvme-cli is not installed at a default location on the worker nodes, for example on immutable operating systems such as Talos, Flatcar, or Bottlerocket.

| Parameter | Type | Default | Description |
|---|---|---|---|
| `nvmeCliPath` | string | `""` | Absolute path to the nvme-cli binary on the worker nodes. When non-empty, the chart sets `X_CSI_NVME_CLI_PATH` in the node DaemonSet `driver` container. Controller pods are not affected. |

Behavior:

- **Empty or not set (default):** no environment variable is injected. The driver checks `/sbin/nvme`, `/usr/sbin/nvme`, then `/usr/local/sbin/nvme`.
- **Set:** the configured path is checked first. If it is missing, a symlink, a directory, or not executable, the driver logs an ERROR and falls back to the default paths.
- **Invalid:** a relative path, or a path containing `..`, is rejected and NVMe operations are disabled until the value is corrected. The driver does not fall back to the default paths in this case.

Host mounts:

- The PowerFlex node DaemonSet mounts individual host directories into the driver container. For a path outside `/sbin`, `/usr/sbin`, and `/usr/local/sbin`, the chart mounts the directory containing the binary read-only (hostPath type `Directory`).
- The binary must be in a subdirectory, not directly under the host root (`/`), for example `/opt/nvme-cli/nvme`. A path such as `/nvme` is rejected at render time because it would require mounting `/`.

Example:

```yaml
nvmeCliPath: /usr/local/bin/nvme
```

When you deploy with the CSM Operator, set the same variable in the driver node environment list instead:

```yaml
spec:
  driver:
    node:
      envs:
        - name: X_CSI_NVME_CLI_PATH
          value: /usr/local/bin/nvme
```

## Values Reference

See [`values.yaml`](./values.yaml) for the full parameter reference with inline comments.
