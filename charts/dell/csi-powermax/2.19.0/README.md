# CSI Driver for Dell PowerMax

## Overview

A Helm chart for deploying the Dell CSI Driver for PowerMax on Kubernetes.

## Prerequisites

- Kubernetes 1.25+
- Helm 3.x
- Dell PowerMax array with API access

## Installation

```bash
helm install my-powermax ./csi-powermax -f values.yaml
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

- The PowerMax node DaemonSet already mounts the host filesystem at `/noderoot`, so no additional volume is created for `nvmeCliPath`.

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
