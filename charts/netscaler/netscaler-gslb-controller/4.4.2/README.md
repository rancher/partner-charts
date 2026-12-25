# NetScaler GSLB Controller  

[NetScaler](https://www.netscaler.com/) provides a GSLB controller and load balancing solution which globally monitors applications, collect, and share metrics across different clusters, and provides intelligent load balancing decisions. It ensures better performance and reliability for your Kubernetes applications.[NetScaler GSLB Controller](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/gslb) is the module responsible for the configuration of the NetScaler GSLB devices. 

## TL;DR;

### For Kubernetes
   ```
   helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/

   helm install gslb-controller netscaler/netscaler-gslb-controller --set localRegion=<local-cluster-region>,localCluster=<local-cluster-name>,sitedata[0].siteName=<site1-name>,sitedata[0].siteIp=<site1-ip-address>,sitedata[0].secretName=<site1-login-file>,sitedata[0].siteRegion=<site1-region-name>,sitedata[1].siteName=<site2-name>,sitedata[1].siteIp=<site2-ip-address>,sitedata[1].secretName=<site2-login-file>,sitedata[1].siteRegion=<site2-region-name>,license.accept=yes
   ```

### For OpenShift

   ```
   helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/

   helm install gslb-controller netscaler/netscaler-gslb-controller --set localRegion=<local-cluster-region>,localCluster=<local-cluster-name>,sitedata[0].siteName=<site1-name>,sitedata[0].siteIp=<site1-ip-address>,sitedata[0].secretName=<site1-login-file>,sitedata[0].siteRegion=<site1-region-name>,sitedata[1].siteName=<site2-name>,sitedata[1].siteIp=<site2-ip-address>,sitedata[1].secretName=<site2-login-file>,sitedata[1].siteRegion=<site2-region-name>,license.accept=yes,openshift=true
   ```

> **Important:**
>
> The `license.accept` argument is mandatory. Ensure that you set the value as `yes` to accept the terms and conditions of the NetScaler license.

> **NOTE:**
>
> The CRDs supported by NetScaler will be installed automatically with the installation of the Helm Charts if CRDs are not already available in the cluster.

## Introduction
This Helm chart deploys NetScaler ingress controller in the [Kubernetes](https://kubernetes.io) or in the [Openshift](https://www.openshift.com) cluster using [Helm](https://helm.sh) package manager.

### NetScaler credential hot-reload with HashiCorp Vault

This chart can source the NetScaler (ADC) login credentials — both the local ADC and each GSLB site — from HashiCorp Vault and hot-reload them when they rotate, without restarting the GSLB controller. The feature is opt-in: set `vaultCredentials.enabled=true` and add a Vault Agent sidecar (via `extraContainers`) that renders the credential files into the shared volume the chart mounts at `vaultCredentials.mountPath` (default `/etc/citrix`) — local creds at `username`/`password` and each site's creds under `auth/<siteName>/username|password|mep_password`. Any rotated credential is validated against the target ADC before the controller switches to it, and the controller keeps the last-good credential if a rotation is invalid. But if you already changed the password on that ADC, the last-good credential no longer works either, and the controller cannot log in to that ADC, so fix the value in Vault right away. Requires NetScaler GSLB controller 4.3.x or later. Vault (files) and the Kubernetes secrets (`adcCredentialSecret` for the local ADC, per-site `secretName` for each site) are **not mutually exclusive**: the controller resolves each field file-first (file → `NS_USER`/`NS_PASSWORD` env for the local ADC, and `auth/<siteName>/…` file → `<site>` env per site), so a file always takes precedence and the secret is used only as a fallback for a missing/empty file — and only the file source is hot-reloaded. `vaultCredentials.suppressEnvCredentials` (default `true`) omits the secret env entirely for a Vault-only deployment; set it `false` to keep the secrets as a static start-up fallback. The chart sets the `NS_CRED_HOTRELOAD` environment variable from this flag in both directions, so hot-reload is armed only when you ask for it: an existing `/etc/citrix/username`/`password` secret-as-file mount — supported long before this feature — does not turn it on by itself on upgrade. The chart also accepts `initContainers` (default `[]`; Kubernetes runs init containers to completion before it starts the other containers of the pod), but a Vault Agent init container is optional here: the GSLB controller waits for the credential files at start-up (`vaultCredentials.credentialWaitSeconds`, default `120`), so the sidecar alone is enough. For step-by-step instructions and the full list of `vaultCredentials.*` and sidecar hook variables, see [Use NetScaler credentials stored in a Vault server with NetScaler GSLB controller](https://docs.netscaler.com/us/en/netscaler-k8s-ingress-controller/deployment-solutions/netscaler-gslb-controller/gslb-vault-credentials.html).

```yaml
# optional: the GSLB controller also waits for the credential files at start-up
initContainers:
  - name: vault-agent-init
    image: hashicorp/vault:1.21   # the same image as the sidecar, run as a Vault Agent, not a Vault server
    args: ["agent", "-config=/etc/vault/vault-agent-config.hcl", "-exit-after-auth"]   # write the files once, then exit
    # env and volumeMounts: the same as your vault-agent sidecar in extraContainers
```

### Prerequisites

-  The [Kubernetes](https://kubernetes.io/) version 1.24 or later if using Kubernetes environment.
-  [Kubernetes](https://kubernetes.io/) version 1.29 or later is required to enable API Priority and Fairness (`apiPriorityAndFairness.enabled=true`).
-  The [Openshift](https://www.openshift.com) version 4.8 or later if using OpenShift platform.
-  [Openshift](https://www.openshift.com) version 4.16 or later is required to enable API Priority and Fairness (`apiPriorityAndFairness.enabled=true`).
-  The [Helm](https://helm.sh/) version 3.x or later. You can follow instruction given [here](https://github.com/netscaler/netscaler-helm-charts/blob/master/Helm_Installation_version_3.md) to install the same.

-  The user name and password of the NetScaler VPX or MPX appliance. The NetScaler appliance needs to have system user account (non-default) with certain privileges so that NetScaler ingress controller can configure the NetScaler VPX or MPX appliance. For instructions to create the system user account on NetScaler, see [Create System User Account for NSIC in NetScaler](#create-system-user-account-for-nsic-in-netscaler).

    You can pass user name and password using Kubernetes secrets. Create a Kubernetes secret for the user name and password using the following command:

    ```
       kubectl create secret generic nslogin --from-literal=username='nsic' --from-literal=password='mypassword'
    ```
    - The secrets with credentials needs to be created for all the NetScaler Nodes.

- Creation of secrets is required for the GSLB controller to connect to GSLB devices and push the configuration from the GSLB controller.

   ```
      kubectl create secret generic <secretName for site> --from-literal=username=<username for gslb device> --from-literal=password=<password for gslb device>
   ```
    - The username and password in the above secret specifies the credentials (non-default) of a NetScaler GSLB device user. These secrets are provided as parameters while installing GSLB controller using helm install command for the respective sites and are required to be created in all clusters.

>
> **NOTE:**
>
> Starting from GSLB controller version 2.3.x, a password is required for GSLB site-to-site communication. To enhance security, it is recommended to add an additional key `sitesyncpassword` to the secret. If the `sitesyncpassword` key is not provided, the default `password` key will be used for site-to-site communication. 
>
>     kubectl create secret generic <secretName for site> --from-literal=username=<username for gslb device> --from-literal=password=<password for gslb device> --from-literal=sitesyncpassword=<password for secure site-to-site communication>

- Following configurations needs to be done on the NetScaler's for manually provisioning GSLB sites
  - Add a SNIP (The subnet IP address). For more information, see [IP Addressing in NetScaler](https://docs.netscaler.com/en-us/citrix-adc/current-release/networking/ip-addressing.html).
    ```
    add ip <snip> <netmask>
    ```
  - GSLB sites needs to be configured on all the NetScaler which acts as the GSLB Node.
    ```
    add gslb site <sitename> <snip>
    ```
  - Features like content switching(CS),Load Balancing(LB), SSL, GSLB should be enabled on all the NetScaler Nodes
    ```
    en feature lb,cs,ssl,gslb
    ```
- Above configurations can be automated by the controller by supplying additional parameters
  - Use the following additional parameters:
     ```
      --set nsIP=<NSIP>,adcCredentialSecret=<Secret-for-NetScaler-credentials>
     ```
     Example:
     ```
     helm install gslb-controller netscaler/citrix-gslb-controller --set localRegion=<local-cluster-region>,localCluster=<local-cluster-name>,sitedata[0].siteName=<site1-name>,sitedata[0].siteIp=<site1-ip-address>,sitedata[0].secretName=<site1-login-file>,sitedata[0].siteRegion=<site1-region-name>,sitedata[1].siteName=<site2-name>,sitedata[1].siteIp=<site2-ip-address>,sitedata[1].secretName=<site2-login-file>,sitedata[1].siteRegion=<site2-region-name>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials> --set nsIP=<NSIP>
     ```
  -  You determine the NS_IP IP address needed by the controller to communicate with NetScaler. The IP address might be anyone of the following depending on the type of NetScaler deployment:

   -  (Standalone appliances) NSIP - The management IP address of a standalone NetScaler appliance. For more information, see [IP Addressing in NetScaler](https://docs.netscaler.com/en-us/citrix-adc/current-release/networking/ip-addressing.html).

    -  (Appliances in High Availability mode) SNIP - The subnet IP address. For more information, see [IP Addressing in NetScaler](https://docs.netscaler.com/en-us/citrix-adc/current-release/networking/ip-addressing.htmlddressing.htmlddressing.htmlddressing.htmlddressing.html).

    -  (Appliances in Clustered mode) CLIP - The cluster management IP (CLIP) address for a clustered NetScaler deployment. For more information, see [IP addressing for a cluster](https://docs.netscaler.com/en-us/citrix-adc/current-release/clustering/cluster-overview/ip-addressing.html)l

- For static proximity, the location database has to be applied externally
    ```
    add locationfile /var/netscaler/inbuilt_db/Citrix_Netscaler_InBuilt_GeoIP_DB_IPv4
    ```

#### Create system User account for NSIC in NetScaler

NetScaler ingress controller configures the NetScaler using a system user account of the NetScaler. The system user account should have certain privileges so that the NSIC has permission configure the following on the NetScaler:

-  Add, Delete, or View Content Switching (CS) virtual server
-  Add, Delete, or View GSLB virtual server
-  Configure CS policies and actions
-  Configure Load Balancing (LB) virtual server
-  Configure Service groups
-  Configure user monitors
-  Check the status of the NetScaler appliance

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
       add system user nsic mypassword
    ```

3.  Create a policy to provide required permissions to the system user account. Use the following command:
    ```
       add cmdpolicy nsic-policy ALLOW "(^\S+\s+cs\s+\S+)|(^\S+\s+lb\s+\S+)|(^\S+\s+service\s+\S+)|(^\S+\s+servicegroup\s+\S+)|(^stat\s+system)|(^show\s+ha)|(^\S+\s+ssl\s+certKey)|(^\S+\s+ssl)|(^\S+\s+route)|(^\S+\s+monitor)|(^show\s+ns\s+ip)|(^\S+\s+system\s+file)"
    ```

4.  Bind the policy to the system user account using the following command:
    ```
       bind system user nsic nsic-policy 0
    ```

## Installing the Chart
Add the NetScaler GSLB Controller helm chart repository using command:

```
   helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/
```

### For Kubernetes:
#### 1. NetScaler GSLB Controller
To install the chart with the release name, `my-release`, use the following command:
   ```
   helm install my-release netscaler/netscaler-gslb-controller --set localRegion=<local-cluster-region>,localCluster=<local-cluster-name>,sitedata[0].siteName=<site1-name>,sitedata[0].siteIp=<site1-ip-address>,sitedata[0].secretName=<site1-login-file>,sitedata[0].siteRegion=<site1-region-name>,sitedata[1].siteName=<site2-name>,sitedata[1].siteIp=<site2-ip-address>,sitedata[1].secretName=<site2-login-file>,sitedata[1].siteRegion=<site2-region-name>,license.accept=yes

   ```

> **Note:**
>
> By default the chart installs the recommended [RBAC](https://kubernetes.io/docs/admin/authorization/rbac/) roles and role bindings.

The command deploys NetScaler GSLB controller on Kubernetes cluster with the default configuration. The [configuration](#configuration) section lists the mandatory and optional parameters that you can configure during installation.

### For Openshift:
#### 1. NetScaler GSLB Controller
Add the service account named "mcingress-k8s-role" to the privileged Security Context Constraints of OpenShift:

   ```
   oc adm policy add-scc-to-user privileged system:serviceaccount:<namespace>:mcingress-k8s-role
   ```

To install the chart with the release name, `my-release`, use the following command:
   ```
   helm install my-release netscaler/netscaler-gslb-controller --set localRegion=<local-cluster-region>,localCluster=<local-cluster-name>,sitedata[0].siteName=<site1-name>,sitedata[0].siteIp=<site1-ip-address>,sitedata[0].secretName=<site1-login-file>,sitedata[0].siteRegion=<site1-region-name>,sitedata[1].siteName=<site2-name>,sitedata[1].siteIp=<site2-ip-address>,sitedata[1].secretName=<site2-login-file>,sitedata[1].siteRegion=<site2-region-name>,license.accept=yes,openshift=true
   ```

The command deploys NetScaler GSLB controller on your Openshift cluster in the default configuration. The [configuration](#configuration) section lists the mandatory and optional parameters that you can configure during installation.

### Installed components

The following components are installed:

-  [NetScaler Ingress controller](https://github.com/netscaler/netscaler-k8s-ingress-controller) running as GSLB Controller


## CRDs configuration

CRDs will be installed when we install NetScaler GSLB controller via Helm automatically if CRDs are not installed in cluster already. If you wish to skip the CRD installation step, you can pass the --skip-crds flag. For more information about this option in Helm please see [this](https://helm.sh/docs/chart_best_practices/custom_resource_definitions/).

There are a few examples of how to use these CRDs, which are placed in the folder: [Example-CRDs](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds). Refer to them and install as needed, using the following command:
```kubectl create -f <crd-example.yaml>```

### Resource Quotas
There are various use-cases when resource quotas are configured on the Kubernetes cluster. If quota is enabled in a namespace for compute resources like cpu and memory, users must specify requests or limits for those values; otherwise, the quota system may reject pod creation. The resource quotas for the GSLB controller containers can be provided explicitly in the helm chart.

To set requests and limits for the GSLB controller container, use the variables `resources.requests` and `resources.limits` respectively.

Below is an example of the helm command that configures
- For GSLB Controller container:
```
  CPU request for 500milli CPUs
  CPU limit at 1000m
  Memory request for 512M
  Memory limit at 1000M
```
```
helm install my-release netscaler/netscaler-gslb-controller --set localRegion=<local-cluster-region>,localCluster=<local-cluster-name>,sitedata[0].siteName=<site1-name>,sitedata[0].siteIp=<site1-ip-address>,sitedata[0].secretName=<site1-login-file>,sitedata[0].siteRegion=<site1-region-name>,sitedata[1].siteName=<site2-name>,sitedata[1].siteIp=<site2-ip-address>,sitedata[1].secretName=<site2-login-file>,sitedata[1].siteRegion=<site2-region-name>,license.accept=yes --set resources.requests.cpu=500m,resources.requests.memory=512Mi --set resources.limits.cpu=1000m,resources.limits.memory=1000Mi
```

### Configuration

The following table lists the mandatory and optional parameters that you can configure during installation:

| Parameters | Mandatory or Optional | Default value | Description |
| --------- | --------------------- | ------------- | ----------- |
| license.accept | Mandatory | no | Set `yes` to accept the NSIC end user license agreement. |
| imageRegistry                   | Optional  |  `quay.io`               |  The NetScaler ingress controller image registry             |  
| imageRepository                 | Optional  |  `netscaler/netscaler-k8s-ingress-controller`              |   The NetScaler ingress controller image repository             | 
| imageTag                  | Optional  |  `4.4.2`                |   The NetScaler ingress controller image tag            | 
| pullPolicy | Optional | Always | The NSIC image pull policy. |
| imagePullSecrets | Optional | N/A | Provide list of Kubernetes secrets to be used for pulling the images from a private Docker registry or repository. For more information on how to create this secret please see [Pull an Image from a Private Registry](https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/). |
| nsIP | Optional | N/A | The IP address of the NetScaler device. For details, see [Prerequisites](#prerequistes). |
| nsPort | Optional | 443 | The port used by NSIC to communicate with NetScaler. You can use port 80 for HTTP. |
| nsProtocol | Optional | HTTPS | The protocol used by NSIC to communicate with NetScaler. You can also use HTTP on port 80. |
| adcCredentialSecret | Optional | N/A | The kubernetes secret containing login credentials for the NetScaler VPX or MPX. For information on how to create the secret keys, see [Prerequisites](#prerequistes). |
| secretStore.enabled | Optional | False | Set to "True" for deploying other Secret Provider classes  |
| secretStore.username | Optional | N/A | if `secretStore.enabled`, `username` of NetScaler will be fetched from the Secret Provider  |
| secretStore.password | Optional | N/A | if `secretStore.enabled`, `password` of NetScaler will be fetched from the Secret Provider  |
| nitroReadTimeout | Optional | 20 | The nitro Read timeout in seconds, defaults to 20 |
| haResync.probeFrequency | Optional | 10 | HA state poll interval in seconds, 1-300. Sets `NS_PROBE_FREQUENCY`. |
| haResync.enabled | Optional | yes | HA config-loss resync on or off. `no`, `false`, `off` or `n` (any case) turns it off; any other value turns it on. Sets `NS_HA_RESYNC`. While it is on, the chart creates the ConfigMap `<fullname>-ha-resync-state` (for example `my-release-netscaler-gslb-controller-ha-resync-state`) where the controller keeps its HA state, passes its name in `HA_DURABLE_CM_NAME`, and adds a Role and RoleBinding `<fullname>-ha-resync` that allow only get and patch on that ConfigMap. The ConfigMap is kept on `helm uninstall` and when you turn the feature off; delete it with `kubectl delete configmap` for a full cleanup. `helm upgrade --force` replaces it and clears the saved state. If you manage RBAC yourself (`createClusterRoleAndBinding: false`), grant the controller service account get and patch on that ConfigMap. Every `haResync` key is optional: leave it blank to use the controller default shown in the Default column; a value set in the NSIC ConfigMap takes precedence. |
| haResync.splitBrainPause | Optional | no | Pause auto-resync while HA sync is split-brain, `yes` or `no` (`true`/`false` also work). Sets `NS_HA_SPLITBRAIN_PAUSE`. |
| haResync.settleSec | Optional | 15 | Quiet window in seconds after a failover or degrade before a resync, 1-3600. Sets `HA_RESYNC_SETTLE_SEC`. |
| haResync.stableSec | Optional | 15 | Seconds HA sync must stay healthy before a resync, 1-3600. Sets `HA_RESYNC_STABLE_SEC`. |
| haResync.healConfirmSec | Optional | 30 | Hold and verify window in seconds before the dirty marker is cleared, 1-3600. Sets `HA_HEAL_CONFIRM_SEC`. |
| haResync.cooldownSec | Optional | 60 | Minimum gap in seconds between two resyncs, 1-3600. Sets `HA_RESYNC_COOLDOWN_SEC`. |
| haResync.backoffBaseSec | Optional | 30 | Resync backoff base in seconds, doubled per resync, 1-3600. Sets `HA_RESYNC_BACKOFF_BASE_SEC`. |
| haResync.backoffMaxSec | Optional | 600 | Resync backoff ceiling in seconds, 1-3600. Sets `HA_RESYNC_BACKOFF_MAX_SEC`. |
| haResync.detectMaxAttempts | Optional | 3 | Retries before an UNKNOWN HA read is trusted, 1-20. Sets `HA_DETECT_MAX_ATTEMPTS`. |
| haResync.detectRetryBackoffSec | Optional | 2 | Seconds between those retries, 1-60. Sets `HA_DETECT_RETRY_BACKOFF_SEC`. |
| haResync.healthStaleMult | Optional | 3 | Poll intervals with no fresh HA read before HA health counts as stale, 1-10. Sets `HA_HEALTH_STALE_MULT`. |
| haResync.healthStaleFallbackSec | Optional | 10 | Stale window in seconds when `probeFrequency` is not set, 1-3600. Sets `HA_HEALTH_STALE_FALLBACK_SEC`. |
| haResync.unknownConfirmPolls | Optional | 1 | UNKNOWN or stale HA reads in a row before a write during them marks the HA pair dirty, 0-10; 0 marks it dirty at once. Sets `HA_UNKNOWN_CONFIRM_POLLS`. |
| haResync.breakerEnabled | Optional | true | Turns the resync circuit breaker on or off, `true` or `false`. Sets `HA_RESYNC_BREAKER_ENABLED`. |
| haResync.breakerMaxAttempts | Optional | 5 | Consecutive failed resyncs that trip the breaker, 3-10. Sets `HA_RESYNC_MAX_ATTEMPTS`. |
| haResync.breakerSplitBrainPolls | Optional | 3 | Split-brain polls before the breaker trips at once, 1-20. Sets `HA_BREAKER_SPLITBRAIN_POLLS`. |
| haResync.breakerLifetimeMax | Optional | No limit | Rolling limit on the total number of resyncs, 1-1000; blank means no limit. Sets `HA_BREAKER_LIFETIME_MAX`. |
| haResync.breakerHealSec | Optional | 100 | Healthy seconds before the breaker resets its failure count and re-arms, 1-3600. Sets `HA_BREAKER_HEAL_SEC`. |
| logLevel | Optional | INFO | The loglevel to control the logs generated by NSIC. The supported loglevels are: CRITICAL, ERROR, WARNING, INFO, DEBUG, TRACE and NONE. For more information, see [Logging](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/configure/log-levels.md).|
| gseAutoCreation | Optional | true | Sets the `GSE_AUTOCREATION` environment variable of the GSLB controller. When `true`, the controller creates and updates the GlobalServiceEntries (GSEs) of the local GlobalTrafficPolicy targets from Ingresses, Services of type LoadBalancer, and Gateway API routes. It also deletes these GSEs, even GSEs that you created yourself, for example, when a GlobalTrafficPolicy no longer uses a target. Set it to `false` if you create all the GSEs yourself: the controller then does not create, update, or delete any GSE, and does not list or watch Ingresses. Only `true` and `false` are valid, in any letter case, and an empty value means `true`. Any other value is rejected, and the controller does not start. Requires a NetScaler GSLB controller image of version 4.3.x or later; an older image ignores this value. For more information, see [Turn off automatic GSE creation](https://docs.netscaler.com/us/en/netscaler-k8s-ingress-controller/deployment-solutions/netscaler-gslb-controller/gslb.html#turn-off-automatic-gse-creation). |
| disableAPIServerCertVerify | Optional | False | Set this parameter to True for disabling API Server certificate verification. |
| kubernetesURL | Optional | N/A | The kube-apiserver url that NSIC uses to register the events. If the value is not specified, NSIC uses the [internal kube-apiserver IP address](https://kubernetes.io/docs/tasks/access-application-cluster/access-cluster/#accessing-the-api-from-a-pod). |
| entityPrefix | Optional | k8s | The prefix for the resources on the NetScaler VPX/MPX. |
| openshift | Optional | false | Set this argument if OpenShift environment is being used. |
| localRegion | Mandatory | N/A | The region where this controller is deployed. |
| localCluster | Mandatory | N/A | The Cluster Name where this controller is deployed. |
| localSiteSelection | Optional | false | Set this parameter to prioritize the local site when configuring the priority order for GSLB services. Enabling this will create a ConfigMap to apply the configuration on the NetScaler. |
| serviceAccount.create | Mandatory | true | Create serviceAccount for NetScaler GSLB Controller |
| serviceAccount.tokenExpirationSeconds | Mandatory | 31536000 | Time in seconds when the token of serviceAccount get expired |
| serviceAccount.name | Optional | "" | Name of the ServiceAccount for the NetScaler GSLB Controller. If you want to use a ServiceAccount that you have already created and manage yourself, specify its name here and set serviceAccount.create to false. |
| createClusterRoleAndBinding | Mandatory | true | If you want to use a ClusterRole and Cluster Role Binding that you have already created and manage yourself then set to false. Please make sure you have bound the serviceaccount with the cluster role properly.  |
| sitedata | Mandatory | N/A | The list containing NetScaler Site details like IP, Name, Region, Secret |
| sitedata[0].siteName | Mandatory | N/A | The siteName of the first GSLB site |
| sitedata[0].siteIp | Mandatory | N/A | The siteIp of the first GSLB Site |
| sitedata[0].siteMask | Optional | "255.255.255.0" | The netmask of the first GSLB Site IP|
| sitedata[0].secretName | Mandatory | N/A | The secret containing login credentials of first site |
| sitedata[0].siteRegion | Mandatory | N/A | The SiteRegion of the first site |
| sitedata[0].sitePublicip | Optional | siteIp | The site public IP of the first GSLB Site |
| vaultCredentials.enabled | Optional | false | Read the NetScaler credentials of the local NetScaler and of each site from files that a Vault Agent sidecar, added via `extraContainers`, writes under `vaultCredentials.mountPath`, and hot-reload them when they rotate. See [NetScaler credential hot-reload with HashiCorp Vault](#netscaler-credential-hot-reload-with-hashicorp-vault). |
| vaultCredentials.mountPath | Optional | /etc/citrix | Where the shared in-memory credential volume (`citrix-creds`) is mounted in the GSLB controller container. Your sidecar mounts the same volume and writes the credential files there. |
| vaultCredentials.credentialWaitSeconds | Optional | 120 | Seconds the GSLB controller waits at start-up for the credential files before it fails. `0` means no wait. |
| vaultCredentials.suppressEnvCredentials | Optional | true | With `vaultCredentials.enabled`, leave out the `NS_USER`/`NS_PASSWORD` env and the credential env of each site, so the controller uses only the files. Set to `false` to keep that env as a start-up fallback. |
| initContainers | Optional | [] | Init containers to add to the pod. Kubernetes runs them to completion before it starts the other containers. |
| extraContainers | Optional | [] | Extra containers to add to the pod, for example a Vault Agent sidecar that writes the credential files. |
| extraEnv | Optional | [] | Extra environment variables to add to the GSLB controller container. |
| gatewayAPI.enabled | Optional | true | Adds a read-only rule (get, list, watch) on `gateways`, `httproutes`, `tcproutes` and `udproutes` in `gateway.networking.k8s.io` to the GSLB controller's ClusterRole, so that a GTP host with a `routeRef` can resolve its Gateway endpoint. Set to `false` to leave the rule out, for example on clusters that run another Gateway API implementation. |
| apiPriorityAndFairness.enabled | Optional | false | Enable API Priority and Fairness flow control for the controller's API server requests. Creates a PriorityLevelConfiguration and FlowSchema. |
| apiPriorityAndFairness.priorityLevelConfiguration.nominalConcurrencyShares | Optional | 40 | Relative weight of this priority level vs other levels (default workload gets 30). |
| apiPriorityAndFairness.priorityLevelConfiguration.lendablePercent | Optional | 25 | Percentage of seats that can be lent to other priority levels when idle. |
| apiPriorityAndFairness.priorityLevelConfiguration.limitResponse.type | Optional | Queue | Type of limit response. |
| apiPriorityAndFairness.priorityLevelConfiguration.limitResponse.queuing.queues | Optional | 16 | Number of shuffle-sharded queues. |
| apiPriorityAndFairness.priorityLevelConfiguration.limitResponse.queuing.handSize | Optional | 4 | Spread factor per flow. |
| apiPriorityAndFairness.priorityLevelConfiguration.limitResponse.queuing.queueLengthLimit | Optional | 100 | Max pending requests per queue. |
| apiPriorityAndFairness.flowSchema.matchingPrecedence | Optional | 1000 | Matching precedence for the FlowSchema (lower = higher priority; system uses 0-999). |
| apiPriorityAndFairness.flowSchema.distinguisherMethod.type | Optional | ByNamespace | Method to distinguish flows. Supported values: ByNamespace, ByUser. |

Alternatively, you can define a YAML file with the values for the parameters and pass the values while installing the chart.

For example:
   ```
   helm install my-release netscaler/netscaler-gslb-controller -f values.yaml
   ```

Your values.yaml should look something like this:
   ```
   license:
   accept: yes

   localRegion: "east"
   localCluster: "cluster1"

   entityPrefix: "k8s"

   sitedata:
   - siteName: "site1"
     siteIp: "x.x.x.x"
     siteMask:
     sitePublicIp:
     secretName: "secret1"
     siteRegion: "east"
   - siteName: "site2"
     siteIp: "x.x.x.x"
     siteMask:
     sitePublicIp:
     secretName: "secret2"
     siteRegion: "west"
   ```

## Upgrading the GTP CRD

The GlobalTrafficPolicy CRD now limits the monitor fields: `interval`, `respTimeout` and `downTime` at least 1, `retries` 1-127, `failureRetries` 0-32, `successRetries` 1-32, and `deviation` at least 0. On Kubernetes older than 1.30 (no CRD validation ratcheting), a stored GTP with a value out of range, such as `retries: 0`, rejects every later edit until that field is fixed. Check your GTPs and fix such values before you apply the new CRD:

   ```
   kubectl get globaltrafficpolicies -A -o yaml | grep -nE 'retries|interval|respTimeout|downTime|deviation'
   ```

## Uninstalling the Chart
To uninstall/delete the ```my-release``` deployment:

   ```
   helm delete my-release
   ```

The command removes all the Kubernetes components associated with the chart and deletes the release.

## Related documentation

- [NetScaler GSLB controller Documentation](https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/gslb/gslb.html)
- [NetScaler GSLB controller GitHub](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/gslb)

