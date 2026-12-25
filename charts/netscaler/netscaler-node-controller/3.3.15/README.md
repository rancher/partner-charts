# NetScaler Node Controller

In Kubernetes environments, sometimes the services are exposed for external access through an ingress device. To route the traffic into the cluster from outside via ingress device, proper routes should be configured between Kubernetes cluster and ingress device. [NetScaler](https://www.netscaler.com/) provides a Controller for NetScaler MPX (hardware) and NetScaler VPX (virtualized) to creates network between the Kubernetes cluster and NetScaler VPX/MPX device when they are deployed as an ingress device for a Kubernetes cluster.

## TL;DR;

```
   helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/

   helm install nsnc netscaler/netscaler-node-controller --set license.accept=yes,nsIP=<NSIP>,vtepIP=<NetScaler SNIP>,vxlan.id=<VXLAN ID>,vxlan.port=<VXLAN PORT>,network=<IP-address-range-for-VTEP-overlay>,adcCredentialSecret=<Secret-for-NetScaler-credentials>,cniType=<CNI-overlay-name>
```

> **Important:**
>
> The `license.accept` argument is mandatory. Ensure that you set the value as `yes` to accept the terms and conditions of the NetScaler license.

## Introduction
This Helm chart deploys NetScaler node controller in the [Kubernetes](https://kubernetes.io) or in the [Openshift](https://www.openshift.com) cluster using [Helm](https://helm.sh) package manager.

### Self-healing and health checks (3.1.0)

From chart `3.1.0` the Node Controller self-heals the per-node `kube-nsnc-router` pods and exposes Kubernetes-native health checks:

- **Per-node self-healing** — if a router pod is deleted, fails, or hangs in `Pending`, the controller recreates only that node's pod, on its existing VXLAN endpoint IP. Healthy nodes are untouched (no fleet-wide restart).
- **Durable VTEP IP** — each node's overlay IP is persisted and reused across pod recreates and controller restarts, so the NetScaler PBR next-hop is not churned on upgrade.
- **Health probes** — controller and router pods carry liveness/readiness probes, gated by `healthProbes.enabled` (default `true`; requires controller image `3.1.0+`). See the `healthProbes` values and **note 4** below on partial rollback.
- **VXLAN port** — choose a `vxlan.port` that does not collide with the cluster CNI (Calico uses `4789`; use e.g. `4790`). A collision parks the router pod (Running/NotReady) instead of crash-looping.
- **Router image** — from Node Controller 3.3 the router pods run the node controller image, so clusters without internet access mirror one image. Router pods always pull it (pull policy `Always`), so every node must reach that registry or mirror. `nsncRouterImage` (default empty) is only for a custom router image; Node Controller 3.3 replaces only an `nsnc-router` or `cnc-router` image set there and uses any other one as given. With an image older than 3.3, the chart passes `quay.io/netscaler/nsnc-router:2.2.9` as before.

### NetScaler credential hot-reload with HashiCorp Vault (Node Controller 3.3)

This chart can source the NetScaler (ADC) login credentials from HashiCorp Vault and hot-reload them when they rotate, without restarting the Node Controller. The feature is opt-in: set `vaultCredentials.enabled=true` and add a Vault Agent sidecar (via `extraContainers`) that renders the `username` and `password` files into the shared credential volume the chart mounts at `vaultCredentials.mountPath` (default `/etc/citrix`); `adcCredentialSecret` then becomes optional. Because the Node Controller authenticates to the NetScaler per request, a rotated credential — validated against the NetScaler before it is adopted — is used once two checks in a row have read it: the checks run every `NS_CRED_RELOAD_INTERVAL` seconds (default 30, from 5 to 86400; set it with `extraEnv`), so with the default a rotation takes effect within about 60 seconds after the files change. The controller keeps using the last-good credential if a rotation is invalid. But if you already changed the password on the NetScaler, the last-good credential no longer works either, and the Node Controller cannot configure the NetScaler, so fix the value in Vault right away. Requires NetScaler Node Controller 3.3 or later: older images do not read the credential files, and `helm install` and `helm upgrade` fail for them while `vaultCredentials.suppressEnvCredentials` is `true` and the image tag is a version number (the chart does not check a digest or another tag); with `false`, they use only the secret. Vault (files) and `adcCredentialSecret` are **not mutually exclusive**: the controller resolves each field file-first (IP-keyed file → flat file → `NS_USER`/`NS_PASSWORD` from `adcCredentialSecret`), so a file always takes precedence and the secret is used only as a fallback for a missing/empty file — and only the file source is hot-reloaded. `vaultCredentials.suppressEnvCredentials` (default `true`) omits the `adcCredentialSecret` env entirely for a Vault-only deployment (making `adcCredentialSecret` optional); set it `false` to keep the secret as a static start-up fallback. The chart also accepts `initContainers` (default `[]`; Kubernetes runs init containers to completion before it starts the other containers of the pod). With the default `vaultCredentials.suppressEnvCredentials: true`, a Vault Agent init container is optional: the Node Controller waits for the credential files at start-up (`vaultCredentials.credentialWaitSeconds`, default `120`), so the sidecar alone is enough. If you set it to `false`, the Node Controller starts with the secret and switches to the files once the sidecar has written them and NetScaler accepts them; a one-shot Vault Agent init container (the same as the sidecar, plus `-exit-after-auth`) is needed only to start with the Vault value, and it keeps the pod from starting while Vault is down. For step-by-step instructions and the full list of `vaultCredentials.*` and sidecar hook variables, see [Use NetScaler credentials stored in a Vault server with NetScaler Node Controller](https://docs.netscaler.com/us/en/netscaler-k8s-ingress-controller/configure/network/node-controller-vault-credentials.html).

```yaml
# optional: the pod starts with the Vault value, but cannot start while Vault is down
initContainers:
  - name: vault-agent-init
    image: hashicorp/vault:1.21   # the same image as the sidecar, run as a Vault Agent, not a Vault server
    args: ["agent", "-config=/etc/vault/vault-agent-config.hcl", "-exit-after-auth"]   # write the files once, then exit
    # env and volumeMounts: the same as your vault-agent sidecar in extraContainers
```

**Rejected credentials (Node Controller 3.3 or later):** with `vaultCredentials.enabled`, a credential that NetScaler rejects does not restart the pod. At start-up the pod stays Running but not Ready, logs one ERROR and waits for changed files; at run time the controller pauses its NetScaler requests and turns NotReady until a changed file is accepted. Fix the value in Vault and the controller continues without a restart. If you fix NetScaler instead and the Vault value stays the same (for example, the user is enabled again or the password is set back), the controller does not test that unchanged value again: run `kubectl -n <namespace> rollout restart deployment/<fullname>` once NetScaler accepts that value. `helm install --wait` times out while the pod waits. With `adcCredentialSecret` only, a wrong password still stops the controller at start-up (CrashLoopBackOff) until you fix the secret.

### NetScaler certificate validation (Node Controller 3.3)

By default, the node controller does not verify the certificate of the NetScaler management interface. To verify it, store the CA certificate (PEM) that signed the management certificate as `nsCA.pem` in a secret, and set `nsValidateCert` and `nsCertSecret`:

```
kubectl create secret generic nscacert --from-file=nsCA.pem=<path-to-ca.pem> -n <namespace>
helm install my-release netscaler/netscaler-node-controller ... --set nsValidateCert=true,nsCertSecret=nscacert
```

The chart mounts the `nsCA.pem` key of the secret read-only at `/etc/cacerts` and sets `NS_VALIDATE_CERT=yes` and `NS_CACERT_PATH=/etc/cacerts/nsCA.pem`.

- The management certificate needs a Subject Alternative Name for `nsIP`: an IP SAN when `nsIP` is an IP address, a DNS SAN when it is a host name. The common name is not used, so the default self-signed NetScaler certificate fails the check. In a high-availability pair, the certificate on both nodes needs the SNIP that you set as `nsIP`; in a cluster, the CLIP.
- The CA file is read once at start-up: restart the controller after you change the secret. If the file cannot be read, has no certificate, or any CERTIFICATE block in it is not a valid certificate, the controller stops at start-up. A CA certificate outside its validity window is loaded with a WARN at start-up, and a NetScaler certificate that chains only to it fails the check.
- A failed check logs one ERROR with the reason, naming the certificate that failed: the NetScaler certificate, or a CA certificate by its subject. No request or password is sent to NetScaler until the check passes, and redirects from NetScaler are not followed; a failed check never counts as a failed login, and the pending changes are retried.
- Check that the controller logs `NetScaler certificate validation is on` at start-up.
- `helm install` fails when `nsValidateCert` is set with an image older than 3.3 (which ignores it), without `nsCertSecret`, or when `extraEnv`, `extraVolumeMounts`, `extraVolumes` or `vaultCredentials.mountPath` already use `NS_VALIDATE_CERT`, `NS_CACERT_PATH`, `/etc/cacerts` or the volume name `ns-cacert`.

### Prerequisites

-  The [Kubernetes](https://kubernetes.io/) version 1.24 or later if using Kubernetes environment.
-  The [Openshift](https://www.openshift.com) version 4.11 or later if using OpenShift platform with Node Controller 3.3 or later, and 4.8 or later with an image whose tag is a version older than 3.3. With a 3.3 image, `helm uninstall` runs a hook pod that sets a seccomp profile, and the default `restricted` SCC of OpenShift 4.8 to 4.10 refuses such a pod. The chart also renders that hook for an older image given by a digest or by a tag that is not a version number: on OpenShift 4.8 to 4.10, set `uninstallHook.enabled=false` for such an image.
-  The [Helm](https://helm.sh/) version 2.x or later. You can follow instruction given [here](https://github.com/netscaler/netscaler-helm-charts/blob/master/Helm_Installation_version_3.md) to install the same.
-  You determine the ingress NetScaler IP address needed by the controller to communicate with NetScaler. The IP address might be anyone of the following depending on the type of NetScaler deployment:

   -  (Standalone appliances) NSIP - The management IP address of a standalone NetScaler appliance. For more information, see [IP Addressing in NetScaler](https://docs.netscaler.com/en-us/citrix-adc/current-release/networking/ip-addressing.html).

    -  (Appliances in High Availability mode) SNIP - The subnet IP address. For more information, see [IP Addressing in NetScaler](https://docs.netscaler.com/en-us/citrix-adc/current-release/networking/ip-addressing.html).

-  You determine the ingress NetScaler SNIP. This IP address is used to establish an overlay network between the Kubernetes clusters needed by the controller to communicate with NetScaler.
-  The user name and password of the NetScaler VPX or MPX appliance used as the ingress device. The NetScaler appliance needs to have system user account (non-default) with certain privileges so that NetScaler Node controller can configure the NetScaler VPX or MPX appliance. For instructions to create the system user account on NetScaler, see [Create System User Account for NSNC in NetScaler](#create-system-user-account-for-netscaler-node-controller-in-netscaler-adc)

    You have to pass user name and password using Kubernetes secrets. Create a Kubernetes secret for the user name and password using the following command:

    ```
       kubectl create secret generic nslogin --from-literal=username='nsnc' --from-literal=password='mypassword'
    ```

#### Create system User account for NetScaler node controller in NetScaler

NetScaler node controller configures the NetScaler using a system user account of the NetScaler. The system user account should have certain privileges so that the NSNC has permission configure the following on the NetScaler:

- Add, Delete, or View routes
- Add, Delete, or View arp
- Add, Delete, or View Vxlan
- Add, Delete, or View IP

> **Note:**
>
> The system user account would have privileges based on the command policy that you define.

To create the system user account, do the following:

1.  Log on to the NetScaler appliance. Perform the following:
    1.  Use an SSH client, such as PuTTy, to open an SSH connection to the NetScaler appliance.

    2.  Log on to the appliance by using the administrator credentials.

2.  Create the system user account using the following command:

    ```
       add system user <username> <password>
    ```

    For example:

    ```
       add system user nsnc mypassword
    ```

3.  Create a policy to provide required permissions to the system user account. Use the following command:

    ```
       add cmdpolicy nsnc-policy ALLOW  (^\S+\s+arp)|(^\S+\s+arp\s+.*)|(^\S+\s+route)|(^\S+\s+route\s+.*)|(^\S+\s+vxlan)|(^\S+\s+vxlan\s+.*)|(^\S+\s+ns\s+ip)|(^\S+\s+ns\s+ip\s+.*)|(^\S+\s+bridgetable)|(^\S+\s+bridgetable\s+.*)
    ```

4.  Bind the policy to the system user account using the following command:

    ```
       bind system user nsnc nsnc-policy 0
    ```

## Installing the Chart
1. Add the NetScaler Node Controller helm chart repository using command:
   ```
     helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/
   ```

2. To install the chart with the release name, `my-release`, use the following command:
   ```
     helm install my-release netscaler/netscaler-node-controller --set license.accept=yes,nsIP=<NSIP>,vtepIP=<NetScaler SNIP>,vxlan.id=<VXLAN ID>,vxlan.port=<VXLAN PORT>,network=<IP-address-range-for-VTEP-overlay>,adcCredentialSecret=<Secret-for-NetScaler-credentials>
   ```

> **Note:**
>
> By default the chart installs the recommended [RBAC](https://kubernetes.io/docs/admin/authorization/rbac/) roles and role bindings.

The command deploys NetScaler node controller on Kubernetes cluster with the default configuration. The [configuration](#configuration) section lists the mandatory and optional parameters that you can configure during installation.

### Installed components

The following components are installed:

-  [NetScaler Node Controller](https://github.com/netscaler/netscaler-k8s-node-controller)

### Configuration

The following table lists the mandatory and optional parameters that you can configure during installation:

| Parameters | Mandatory or Optional | Default value | Description |
| --------- | --------------------- | ------------- | ----------- |
| license.accept | Mandatory | no | Set `yes` to accept the NSNC end user license agreement. |
| imageRegistry                   | Mandatory  |  `quay.io`               |  The NSNC image registry             |  
| imageRepository                 | Mandatory  |  `netscaler/netscaler-k8s-node-controller`              |   The NSNC image repository             | 
| imageTag                  | Mandatory  |  `3.3.15`              |  The NSNC image tag            | 
| pullPolicy | Mandatory | IfNotPresent | The NSNC image pull policy. Router pods of Node Controller 3.3 or later run the same image with the pull policy `Always`, so every node must reach its registry or a mirror. |
| nameOverride | Optional | N/A | String to partially override deployment fullname template with a string (will prepend the release name). Do not change it on an installed release; see [Upgrading the Chart](#upgrading-the-chart). |
| fullnameOverride | Optional | N/A | String to fully override deployment fullname template with a string. Do not change it on an installed release; see [Upgrading the Chart](#upgrading-the-chart). |
| adcCredentialSecret | Mandatory unless `vaultCredentials.enabled` and `vaultCredentials.suppressEnvCredentials` are true (Node Controller 3.3 or later) | N/A | The secret key to log on to the NetScaler VPX or MPX. For information on how to create the secret keys, see [Prerequisites](#prerequistes). |
| vaultCredentials.enabled | Optional | false | Read the NetScaler credentials from files that a Vault Agent sidecar, added via `extraContainers`, writes under `vaultCredentials.mountPath`, and hot-reload them when they rotate (Node Controller 3.3 or later). See [NetScaler credential hot-reload with HashiCorp Vault](#netscaler-credential-hot-reload-with-hashicorp-vault-node-controller-33). |
| vaultCredentials.mountPath | Optional | /etc/citrix | Where the shared in-memory credential volume (`citrix-creds`) is mounted in the NSNC container. Your sidecar mounts the same volume and writes the `username` and `password` files there. |
| vaultCredentials.credentialWaitSeconds | Optional | 120 | Seconds NSNC waits at start-up for the credential files before it fails. `0` means no wait. |
| vaultCredentials.suppressEnvCredentials | Optional | true | With `vaultCredentials.enabled`, leave out the `NS_USER`/`NS_PASSWORD` env from `adcCredentialSecret`, so NSNC uses only the files. Set to `false` to keep the secret as a fallback: NSNC starts with it and switches to the files once they are written. |
| nsValidateCert | Optional | false | Verify the NetScaler management certificate (Node Controller 3.3 or later). Sets `NS_VALIDATE_CERT=yes` and `NS_CACERT_PATH=/etc/cacerts/nsCA.pem`. See [NetScaler certificate validation](#netscaler-certificate-validation-node-controller-33). |
| nsCertSecret | Mandatory when nsValidateCert is true | "" | Secret with the CA certificate of the NetScaler management certificate under the key `nsCA.pem`. The chart mounts only that key, read-only, at `/etc/cacerts`. |
| nsIP | Mandatory | N/A | The IPaddress or Hostname of the NetScaler device. For details, see [Prerequisites](#prerequistes). |
| vtepIP | Mandatory | N/A | The NetScaler SNIP. |
| network | Mandatory | N/A | The IP address range that NSNC uses to configure the VTEP overlay end points on the Kubernetes nodes. |
| vxlan.id | Mandatory | N/A | A unique VXLAN VNID to create a VXLAN overlay between Kubernetes cluster and the ingress devices. |
| vxlan.port | Mandatory | N/A | The VXLAN port that you want to use for the overlay. |
| cniType | Mandatory | N/A | The CNI used in k8s cluster. Valid values: flannel, calico, canal, weave, cilium, ovn |
| dsrIPRange | Optional | N/A | This IP address range is used for DSR Iptable configuration on nodes. Both IP and subnet must be specified in format : "xx.xx.xx.xx/xx"  |
| clusterName | Optional | N/A | Unique identifier for the kubernetes cluster on which NSNC is deployed. If Provided NSNC will configure PolicyBasedRoutes instead of static Routes. For details, see [NSNC-PBR-SUPPORT](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/network/pbr.md#configure-pbr-using-the-citrix-node-controller) |
| nsncConfigMap.name | Optional | N/A | ConfigMapName which NSNC will watch for to add/delete configurations. If not set, it is `<fullname>`, the ConfigMap that the install NOTES name. Do not change it on an installed release; see [Upgrading the Chart](#upgrading-the-chart). |
| nsncConfigMap.tolerationsInJson | Optional | N/A | Tolerations to be associated with the Kube-nsnc-router pods. Provide in the appropriate JSON format `--set-json nsncConfigMap.tolerationsInJson='[{"key": "first","operator": "Equal","value": "one","effect": "NoExecute"},{"key": "second","operator": "Equal","value": "true","effect": "NoExecute"}]'` |
| nsncRouterImage | Optional | "" | Only for a custom router image. Node Controller 3.3 or later runs the router pods on its own image, also when the image set here has `nsnc-router` or `cnc-router` as its last path element, without tag or digest, from any registry or repository path (for example `quay.io/netscaler/nsnc-router:2.2.9`, which `helm upgrade --reuse-values` keeps from chart 3.2.13). Any other image set here is used as given, so it must have the router tools of the 3.3 node controller image; clear a mirror of `nsnc-router` under another name when you upgrade to 3.3. With an image older than 3.3, the chart passes `quay.io/netscaler/nsnc-router:2.2.9` when this is empty; set it (for example to your mirror) if that image has a tag that is not a version number, or only a digest. |
| nsncRouterName | Optional | N/A | The name to be used for ServiceAccount/RBAC/ConfigMap and even as prefix for kube-nsnc-router helper pods. If not set, it is `<release>-kube-nsnc-router`. Do not change it on an installed release; see [Upgrading the Chart](#upgrading-the-chart). |
| terminationGracePeriodSeconds | Optional | 90 | Seconds Kubernetes gives the node controller to stop. If a removal of the NetScaler configuration is running, Node Controller 3.3 or later keeps working on it for up to this value minus 5 seconds (at most 5 minutes). See [Uninstalling the Chart](#uninstalling-the-chart) for sizing. |
| uninstallHook.enabled | Optional | true | On `helm uninstall`, run a pre-delete Job that makes the node controller remove its NetScaler configuration (Node Controller 3.3 or later; never rendered for older image versions). Set `false` if you apply the chart with `helm template` or kustomize. See [Uninstalling the Chart](#uninstalling-the-chart). |
| uninstallHook.waitSeconds | Optional | 180 | How long the Job waits for the removal, 30 to 209 seconds. The Job deadline is this value plus 90 seconds, below the default `helm uninstall --timeout` of 5m. |
| uninstallHook.serviceAccountName | Optional | "" | ServiceAccount of the Job. Empty: the node controller ServiceAccount. For least privilege, use a ServiceAccount with the Role shown in [Uninstalling the Chart](#uninstalling-the-chart). |
| uninstallHook.resources | Optional | See `values.yaml` | CPU and memory requests and limits of the Job. |
| initContainers | Optional | [] | Init containers to add to the pod. Kubernetes runs them to completion before it starts the other containers. |
| extraContainers | Optional | [] | Extra containers to add to the pod, for example a Vault Agent sidecar that writes the credential files. |
| extraEnv | Optional | [] | Extra environment variables to add to the NSNC container. |
| extraVolumes | Optional | [] | Extra volumes to add to the pod, for example the projected ServiceAccount token and the configuration for the Vault Agent sidecar. |
| extraVolumeMounts | Optional | [] | Extra volume mounts to add to the NSNC container. Specify the volumes in `extraVolumes`. |
| serviceAccount.create | Mandatory | true | Create serviceAccount for NetScaler Node Controller |
| serviceAccount.tokenExpirationSeconds | Mandatory | 31536000 | Time in seconds when the token of serviceAccount get expired |
| healthProbes.enabled | Optional | true | Enable Kubernetes liveness/readiness probes on the Node Controller pod. Requires controller image 3.1.0+ (which writes `/tmp/cnc-ready` and `/tmp/cnc-alive`); set `false` if pinning an older image. |
| healthProbes.liveness | Optional | See `values.yaml` | Liveness probe tunables: `initialDelaySeconds`, `periodSeconds`, `timeoutSeconds`, `failureThreshold`, `stalenessThresholdSeconds`. |
| healthProbes.readiness | Optional | See `values.yaml` | Readiness probe tunables: `initialDelaySeconds`, `periodSeconds`, `timeoutSeconds`, `failureThreshold`. |

Alternatively, you can define a YAML file with the values for the parameters and pass the values while installing the chart.

> **Note:**
>
> 1. Ensure that the subnet that you provide in "network" is different from your Kubernetes cluster
> 2. Ensure that the VXLAN ID that you use in vxlan.id does not conflict with the Kubernetes cluster or NetScaler VXLAN VNID
> 3. Ensure that the VXLAN PORT that you use in vxlan.port does not conflict with the Kubernetes cluster or NetScaler VXLAN PORT. For example, Calico in VXLAN mode uses UDP port `4789` by default, so on such clusters set `vxlan.port` to a different value such as `4790`.
> 4. **Partial rollback:** the liveness/readiness probes require a controller image `3.1.0+` (which writes `/tmp/cnc-alive` and `/tmp/cnc-ready`). If you roll back to this chart but pin an older controller image, also roll the chart back or set `healthProbes.enabled=false`, otherwise the liveness probe restarts the pod (CrashLoopBackOff) and blocks the rollback.
> 5. Install one node controller release per namespace. The router pods of all releases in a namespace use the same VXLAN interface on each node (`cncvxlan` and 5 hex characters from the namespace), so the releases break each other's overlay.

For example:
```
   helm install my-release netscaler/netscaler-node-controller -f values.yaml
```

> **Tip:** 
>
> The [values.yaml](https://github.com/netscaler/netscaler-helm-charts/blob/master/netscaler-node-controller/values.yaml) contains the default values of the parameters.

## Upgrading the Chart

The Deployment uses the `Recreate` strategy: in a rollout, such as `helm upgrade`, Kubernetes stops the old node controller before it starts the new one, so two controllers do not change the router pods, the router ConfigMaps or NetScaler at the same time. A node controller pod that is deleted or evicted is replaced at once. With Node Controller 3.3 or later, if it was removing the NetScaler configuration, it keeps working on that for up to `terminationGracePeriodSeconds` minus 5 seconds (at most 5 minutes). If that removal was started by deleting the node controller ConfigMap (by the uninstall hook, or by hand before `helm uninstall`), its replacement resumes the same removal at the same time. `helm upgrade` from chart 3.2.13 or earlier, which used `RollingUpdate`, works because the chart sets `rollingUpdate: null`.

- From Node Controller 3.3, the router pods and the NetScaler configuration stay in place while the controller restarts. When the image changes, the new controller replaces the router pods with the new image one node at a time, which interrupts the traffic of each node for a few seconds.
- A Node Controller older than 3.3 deletes the router pods and the router ConfigMap when it stops. Upgrading from such an image therefore interrupts the overlay traffic until the new controller has recreated them.
- `helm upgrade --reuse-values` keeps all values of the old chart, including `imageTag` and `nsncRouterImage`. Use `--reset-then-reuse-values` (Helm 3.14 or later), or set `imageTag` on the command line. Both also keep an `nsncRouterImage` that you set: when you upgrade to Node Controller 3.3, clear a mirror of the old router image under another name (`--set nsncRouterImage=`), because 3.3 replaces only an image named `nsnc-router` or `cnc-router`.
- Do not change `nsncConfigMap.name`, `nsncRouterName`, `nameOverride` or `fullnameOverride` on an installed release. A new node controller ConfigMap name (`nsncConfigMap.name`, or `nameOverride` or `fullnameOverride` while `nsncConfigMap.name` is not set) can make the old node controller remove the router state and its NetScaler configuration before the new one creates them again, which interrupts the traffic. A new `nsncRouterName` leaves the router pods of the old name running, and nothing removes them later; deleting one of them also removes the VXLAN interface that the new router pod on that node uses, until that pod restarts. To change these values, uninstall and install again. With Node Controller 3.3 or later, a change that renames the node controller ConfigMap can also be made with an upgrade: delete that ConfigMap, wait until `<nsncRouterName>-vtep` is gone (`kubectl -n <namespace> wait --for=delete configmap/<nsncRouterName>-vtep --timeout=300s`), then run `helm upgrade`. Both ways stop the traffic until the overlay is built again. The upgrade way does not work when the ConfigMap keeps its name, as with a new `nsncRouterName` alone: `helm upgrade` then creates that ConfigMap again while the old node controller still runs, and the old node controller creates its router state again. On OpenShift a new `nsncRouterName` also needs the SCC grant of [Step 2](#step-2-create-the-security-context-constraint-openshift-only) for its ServiceAccount.
- If you upgrade with server-side apply and it fails with `spec.strategy.rollingUpdate: Forbidden`, change the strategy once and upgrade again:

  ```
  kubectl -n <namespace> patch deployment <fullname> --type=json -p '[{"op":"remove","path":"/spec/strategy/rollingUpdate"},{"op":"replace","path":"/spec/strategy/type","value":"Recreate"}]'
  ```

## Uninstalling the Chart

```
   helm uninstall my-release -n <namespace>
```

With an image older than 3.3, or with `uninstallHook.enabled=false`, follow the **No hook** note below instead.

The command removes all the Kubernetes components associated with the chart and deletes the release. With Node Controller 3.3 or later, it first runs a pre-delete hook: the Job that the install NOTES name (usually `<fullname>-uninstall`, for example `my-release-netscaler-node-controller-uninstall`), which uses the node controller image and ServiceAccount:

1. It deletes the node controller ConfigMap (`nsncConfigMap.name`, default `<fullname>`). The node controller then removes its NetScaler configuration (routes or PBRs, the bridge table entries of its VXLAN, the VXLAN, the netprofile source IP and the overlay SNIP), reads NetScaler back to check that nothing is left, deletes the router pods (each one removes the VXLAN interface and rules of its node) and the router ConfigMap, and deletes the ConfigMap `<nsncRouterName>-vtep` last.
2. It waits until `<nsncRouterName>-vtep` is gone, for at most `uninstallHook.waitSeconds` (default 180). Then helm deletes the release.

The removal takes about half a second per node at 100 ms per NetScaler request: about 25 seconds for 50 nodes and 90 seconds for 200 nodes. Helm does not show the hook log; follow it while helm waits, or read it within one hour:

```
   kubectl -n <namespace> logs -f --tail=-1 -l app.kubernetes.io/component=uninstall-hook,app.kubernetes.io/instance=<release>
```

If kubectl finds no pod yet, or says that the container is waiting to start, run the command again a few seconds later.

The last line of the log is `RESULT=<result> elapsed=<seconds>s`:

| Result | Meaning | What to do |
| ------ | ------- | ---------- |
| `done` | The node controller removed its configuration, or there was nothing to remove. | Nothing. With `clusterName`, see the netprofile note below. |
| `error` | The removal failed with a reason that needs your action (`credential-rejected` or `adc-certificate`), or no node controller pod was running (a pod that has finished, such as an Evicted one, does not count; the log lists the pods). | Fix the cause, then clean up by hand. |
| `timeout` | The removal did not finish in time. The log shows the last error and the state of the node controller pods. | Clean up by hand. |
| `unknown` | The node controller gave no completion signal within 30 seconds: `<nsncRouterName>-vtep` has no `cnc.citrix.com/cnc-configmap` binding, or is missing while the router ConfigMap or router pods that are not being deleted are left. This happens when the node controller had not started or could not read its ConfigMap when it started, or when `<nsncRouterName>-vtep` was deleted by hand. | Check NetScaler and clean up by hand. |
| `skipped` | `<nsncRouterName>-vtep` belongs to another node controller ConfigMap that exists (another release, or a renamed `nsncConfigMap.name`). Nothing was removed. | Find out which release owns it before you delete anything. |
| `not-run` | The image has no `kubectl` (older than 3.3), or the ConfigMap could not be deleted. | Clean up by hand. |

The hook reads the binding of `<nsncRouterName>-vtep` as the node controller does. A value that is not a valid ConfigMap name, that names `<nsncRouterName>` or `<nsncRouterName>-vtep`, or that names a ConfigMap that no longer exists, is stale: the node controller removes the router state as usual, and the hook waits for it. If the named ConfigMap cannot be read, the node controller keeps the removal pending and the hook keeps waiting. The log shows annotation values quoted, with control characters escaped.

When the removal fails, `<nsncRouterName>-vtep` stays with the annotation `cnc.citrix.com/teardown-error`, whose value starts with the reason and ends with the time of the attempt:

- `credential-rejected`: NetScaler rejected the login of the node controller (`adcCredentialSecret` or the Vault files). The router pods and the router ConfigMap are removed, the NetScaler configuration stays. The hook stops waiting at once, and helm then deletes the release: clean up by hand. While the release is still installed (you removed the configuration before the uninstall, as in the notes below, or `helm uninstall` did not finish), fix the credential and the node controller retries: it re-reads the Vault files without a restart, but reads `adcCredentialSecret` only when it starts, so after you fix that secret run `kubectl -n <namespace> rollout restart deployment/<fullname>`, and run it also after a fix on NetScaler that keeps the Vault value, once NetScaler accepts it. Then wait for `<nsncRouterName>-vtep` to go, or run `helm uninstall` again.
- `adc-certificate`: the NetScaler certificate failed validation (for example its CA, its validity dates, or a SAN for `nsIP`), or NetScaler answered with a redirect, which the node controller did not follow (see [NetScaler certificate validation](#netscaler-certificate-validation-node-controller-33)). The node controller log names the cause. The hook stops waiting at once.
- `adc-unreachable`: the node controller cannot reach NetScaler.
- `adc-error`: NetScaler returned an error, or configuration was left after the removal.
- `k8s-error`: Kubernetes did not delete the router pods or ConfigMaps.

The node controller retries all five. The hook stops at once on the first two, which need your action, and keeps waiting on the last three until `uninstallHook.waitSeconds` ends. It reports each reason once, although every retry updates the time in the value.

### Manual cleanup

Use it after a result other than `done` or `skipped`, after `helm uninstall --no-hooks`, and with an image older than 3.3 (then run the Kubernetes commands below only after the node controller pod is gone, as in the **No hook** note). The hook log prints the NetScaler and Kubernetes commands with your values.

Kubernetes (deleting a router pod gracefully lets it remove the VXLAN interface and rules of its node). The second command deletes only the router pods of this release, as the node controller selects them: pods without an owner whose name is `<nsncRouterName>-` followed by their `cnc.citrix.com/node-id` annotation. Do not select them by name prefix, which also matches the router pods of another release, such as `<nsncRouterName>-b-<node>`. Router pods of older node controllers that have neither the `app.kubernetes.io/name=kube-cnc-router` label nor that annotation are not listed: delete those by name.

```
kubectl -n <namespace> get configmap <nsncRouterName>-vtep -o jsonpath='{.metadata.annotations}'
kubectl -n <namespace> get pods -l app.kubernetes.io/name=kube-cnc-router -o go-template='{{range .items}}{{if and (not .metadata.ownerReferences) .metadata.annotations}}{{if eq .metadata.name (printf "<nsncRouterName>-%v" (index .metadata.annotations "cnc.citrix.com/node-id"))}}pod/{{.metadata.name}}{{"\n"}}{{end}}{{end}}{{end}}' | xargs -r kubectl -n <namespace> delete
kubectl -n <namespace> delete configmap <nsncRouterName> <nsncRouterName>-vtep --ignore-not-found
```

If a node was down, remove the `cncvxlan<5 hex characters>` link of this namespace and the router iptables rules on that node by hand. Find the link with `ip -d link show type vxlan`: its 5 characters are the first 5 of `printf %s <namespace> | md5sum`, and it shows `vxlan id <vxlan.id>`.

NetScaler, in this order (find the entries with `show route`, `show ns pbr`, `show vxlan <vxlan.id>` and `show ns ip`; a PBR is named after the first and last IP of the pod CIDR of its node, such as `cnc-<clusterName>_10.244.1.0-10.244.1.255` for `10.244.1.0/24`):

```
rm route <pod network> <netmask> <gateway>          # without clusterName: each route whose gateway is in network
rm ns pbr cnc-<clusterName>_<first IP>-<last IP>    # with clusterName: one per node, then
apply ns pbrs
rm vxlan <vxlan.id>
unset netprofile cnc-<clusterName>_netprof -srcIP   # with clusterName
rm ns ip <overlay SNIP>                             # annotation cnc.citrix.com/overlay-snip printed above; never EndpointIP or the vtepIP SNIP
```

With `clusterName`, even a clean removal keeps the netprofile `cnc-<clusterName>_netprof` with its source IP unset. Remove it with `rm netprofile cnc-<clusterName>_netprof` when nothing else uses it.

### Notes

- **No hook**: with an image older than 3.3, or with `uninstallHook.enabled=false`, delete the node controller ConfigMap first: `kubectl -n <namespace> delete configmap <nsncConfigMap.name>` (default `<fullname>`, the ConfigMap that the install NOTES name). With 3.3 or later, wait with `kubectl -n <namespace> wait --for=delete configmap/<nsncRouterName>-vtep --timeout=300s`, then run `helm uninstall`. With an older image (no hook is rendered for it when its tag is a version number; otherwise the hook reports `not-run`), nothing deletes `<nsncRouterName>-vtep`, so that wait could only time out, and the node controller can re-create its router pods during its own removal: wait about a minute, run `helm uninstall`, wait until the node controller pod is gone (`kubectl -n <namespace> wait --for=delete pod -l app.kubernetes.io/instance=<release>,app.kubernetes.io/component!=uninstall-hook --timeout=120s`; kubectl 1.21 or older, as on OpenShift 4.8, says `no matching resources found` when it is already gone), then delete the router pods of this release, the router ConfigMap and `<nsncRouterName>-vtep` with the last two Kubernetes commands of the manual cleanup. Check NetScaler. A release installed with chart 3.2.13 or earlier, or upgraded with `--reuse-values` (which keeps the old `imageTag`), gets the hook only after a `helm upgrade` to this chart with a 3.3 image.
- **Large clusters**: above about 330 nodes the removal can take longer than `uninstallHook.waitSeconds` (at most 209). Remove the configuration before the uninstall: delete the node controller ConfigMap, run `kubectl -n <namespace> wait --for=delete configmap/<nsncRouterName>-vtep --timeout=20m`, then run `helm uninstall` (the hook then reports `done` at once).
- **Grace period**: if a removal is still running when the controller is stopped, Node Controller 3.3 or later keeps working on it for up to `terminationGracePeriodSeconds` minus 5 seconds, at most 5 minutes. The default 90 covers about 150 nodes; for larger clusters use about half a second per node plus 15 seconds. After a hook `timeout`, helm deletes the RBAC of the controller together with the Deployment, so the Kubernetes steps of a removal that is still running can fail.
- **The hook can fail the uninstall** when its pod does not start in time (image pull, admission, quota): the Job deadline is `uninstallHook.waitSeconds` + 90 seconds, and with a slow Kubernetes API the script can run 30 seconds past `uninstallHook.waitSeconds`, so the pod must start within about 60 seconds. `helm uninstall` then fails and the release stays in `uninstalling`. Fix the cause and run `helm uninstall` again, or run `helm uninstall --no-hooks`, delete the Job (`kubectl -n <namespace> delete job -l app.kubernetes.io/component=uninstall-hook,app.kubernetes.io/instance=<release>`) and clean up by hand. Keep `helm uninstall --timeout` at its default of 5m or longer.
- **helm template, kustomize and other tools** that apply the chart without the Helm hook handling run the Job at once, which removes the overlay. Set `uninstallHook.enabled=false` (or pass `--no-hooks` to `helm template`) for them.
- **Hook pod**: it uses the controller ServiceAccount with a token that is valid for 10 minutes, so for that time it holds the cluster-wide RBAC of the controller. For least privilege, create a ServiceAccount with the Role below and a RoleBinding (and the image pull secrets the controller uses), and set `uninstallHook.serviceAccountName`. The Role lets the hook read every ConfigMap of the namespace, so that it can check the ConfigMap that `<nsncRouterName>-vtep` names; without that, a binding to another ConfigMap makes the hook wait until `uninstallHook.waitSeconds` ends and report `timeout`: then find out which release owns `<nsncRouterName>-vtep` before you clean up by hand. The pod runs as a non-root user with a read-only root file system and the `RuntimeDefault` seccomp profile; it meets the `restricted` Pod Security Standard and the OpenShift `restricted-v2` SCC. On OpenShift it needs version 4.11 or later: the default `restricted` SCC of OpenShift 4.8 to 4.10 refuses a pod that sets a seccomp profile. If a NetworkPolicy limits egress in the namespace, let the hook pod (label `app.kubernetes.io/component: uninstall-hook`) reach the Kubernetes API.
- Run `helm uninstall` before you delete the namespace.

Role for `uninstallHook.serviceAccountName`:

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: nsnc-uninstall
  namespace: <namespace>
rules:
- apiGroups: [""]
  resources: ["configmaps"]
  verbs: ["get"]
- apiGroups: [""]
  resources: ["configmaps"]
  resourceNames: ["<nsncConfigMap.name>"]   # default <fullname>, the ConfigMap that the install NOTES name
  verbs: ["delete"]
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["list"]
```

# OVN-CNI support for OpenShift using NetScaler node controller

The node controller and router pod now support OVN-Kubernetes, the default CNI in OpenShift 4.x clusters. VXLAN overlay network is established between the OpenShift nodes and the NetScaler® using the `ovn-k8s-mp0` interface.

## Deploy OpenShift with OVN-Kubernetes

### Prerequisites

-  OpenShift 4.x cluster with OVN-Kubernetes CNI
-  NetScaler (NetScaler) reachable from all cluster nodes
-  A dedicated subnet for VTEP overlay (must not overlap with pod or node CIDRs)
-  `kubectl`/`oc` CLI with cluster-admin access

### Step 1: Create the namespace and secret

```bash
oc new-project netscaler

kubectl create secret generic nslogin \
  --from-literal=username='<your-adc-username>' \
  --from-literal=password='<your-adc-password>' \
  -n netscaler
```

Refer [Create System User Account for NSNC in NetScaler](https://github.com/netscaler/netscaler-helm-charts/tree/master/netscaler-node-controller#create-system-user-account-for-netscaler-node-controller-in-netscaler-adc)

### Step 2: Create the Security Context Constraint (OpenShift Only)

Router pods require privileged access on OpenShift. Create a Security Context Constraint (SCC) binding for the service account of the router pods:

```bash
oc adm policy add-scc-to-user privileged system:serviceaccount:<namespace>:<nsncRouterName>
```

Update `<namespace>` and `<nsncRouterName>` (default `<release name>-kube-nsnc-router`).

### Step 3: Deploy the node Controller

```
helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/

helm install nsnc netscaler/netscaler-node-controller --set license.accept=yes,nsIP=<NSIP>,vtepIP=<NetScaler SNIP>,vxlan.id=<VXLAN ID>,vxlan.port=<VXLAN PORT>,network=<IP-address-range-for-VTEP-overlay>,adcCredentialSecret=<Secret-for-NetScaler-credentials>,cniType=<CNI-overlay-name>

```

| Variable | Description | Example |
|---|---|---|
| `nsIP` | NetScaler management IP (NSIP/SNIP/CLIP) | - |
| `adcCredentialSecret` | NetScaler credentials (through secret `nslogin`) | — |
| `network` | VTEP overlay subnet — must not overlap with pod/node CIDRs | `172.16.3.0/24` |
| `vtepIP` | NetScaler SNIP used as VTEP endpoint | `10.10.10.2` |
| `vxlan.id` | VXLAN VNI — must not conflict with existing VXLANs on NetScaler | `175` |
| `vxlan.port` | VXLAN UDP port — must not conflict with existing VXLANs on NetScaler or the cluster CNI (Calico uses `4789`; see note 3) | `4790` |
| `cniType` | **Set to `ovn` for OpenShift OVN-Kubernetes** | `ovn` |
| `nsncRouterImage` | Only for a custom router image; not needed from Node Controller 3.3, which uses any value other than an `nsnc-router` or `cnc-router` image as given | — |
| `image` | Node Controller Image | `quay.io/netscaler/netscaler-k8s-node-controller:3.3.15` |

### Step 4: Verify the deployment

**Check node controller pod is running:**

```bash
kubectl get pods -n netscaler
```

**Check router pods are created per node:**

```bash
kubectl get pods -n netscaler -o wide | grep nsnc-kube-nsnc-router-
```

Router pod names start with `<nsncRouterName>-`, and `nsnc-kube-nsnc-router` is the default `nsncRouterName` of release `nsnc`. With `-o wide` each line also shows the node of the router pod.

**Check the CNC router ConfigMap is populated:**

```bash
kubectl get configmap -n netscaler -o yaml
```

Each node must have entries: `Host-<node>`, `Node-<ip>`, `Mac-<ip>`, `Interface-<ip>`, `CNI-<ip>`.

**Verify on NetScaler:**

```
show vxlan
show bridgetable
show route
show ip
```

Expected: VXLAN tunnel, bridge table entries per node, SNIP, and pod network routes are all present.

## Cleanup / Uninstall

```bash
helm uninstall nsnc -n netscaler
oc adm policy remove-scc-from-user privileged system:serviceaccount:netscaler:nsnc-kube-nsnc-router
```

With an image older than 3.3, or with `uninstallHook.enabled=false`, follow the **No hook** note of [Uninstalling the Chart](#uninstalling-the-chart) instead of the first command, then run the second.

See [Uninstalling the Chart](#uninstalling-the-chart) for what the uninstall removes and for manual cleanup. The second command removes the SCC grant of Step 2 (`<nsncRouterName>` is `nsnc-kube-nsnc-router` by default). The uninstall hook needs no extra SCC: it runs under `restricted-v2` (OpenShift 4.11 or later).

## Limitations

-  With `clusterName`, the uninstall keeps the netprofile `cnc-<clusterName>_netprof` with its source IP unset; remove it with `rm netprofile cnc-<clusterName>_netprof` when nothing else uses it.

## Related documentation

-  [NetScaler node controller Documentation](https://github.com/netscaler/netscaler-k8s-node-controller)
