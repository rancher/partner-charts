# NetScaler Ingress Controller

[NetScaler](https://www.netscaler.com/) provides an Ingress Controller for NetScaler MPX (hardware), NetScaler VPX (virtualized), and [NetScaler CPX](https://docs.netscaler.com/en-us/citrix-adc-cpx//13/about.html) (containerized) for [bare metal](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/deployment/baremetal) and [cloud](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/deployment) deployments. It configures one (or more) NetScaler based on the Ingress resource configuration in [Kubernetes](https://kubernetes.io/) or in [OpenShift](https://www.openshift.com) cluster.

## TL;DR;

### For Kubernetes
   ```
   helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/

   helm install nsic netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>
   ```

### For OpenShift

   ```
   helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/

   helm install nsic netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,openshift=true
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

This chart can source the NetScaler (ADC) login credentials from HashiCorp Vault and hot-reload them when they rotate, without restarting the controller. The feature is opt-in: set `vaultCredentials.enabled=true` and add a Vault Agent sidecar (via `extraContainers`) that renders the `username` and `password` files into the shared credential volume the chart mounts at `vaultCredentials.mountPath` (default `/etc/citrix`); `adcCredentialSecret` then becomes optional. Any rotated credential is validated against the NetScaler before the controller switches to it, and the controller keeps the last-good credential if a rotation is invalid. But if you already changed the password on the NetScaler, the last-good credential no longer works either, and the controller cannot log in, so fix the value in Vault right away. Requires NetScaler Ingress Controller 4.3.x or later. Vault (files) and `adcCredentialSecret` are **not mutually exclusive**: the controller resolves each field file-first (IP-keyed file → flat file → `NS_USER`/`NS_PASSWORD` from `adcCredentialSecret`), so a file always takes precedence and the secret is used only as a fallback for a missing/empty file — and only the file source is hot-reloaded. `vaultCredentials.suppressEnvCredentials` (default `true`) omits the `adcCredentialSecret` env entirely for a Vault-only deployment (making `adcCredentialSecret` optional); set it `false` to keep the secret as a static start-up fallback. The chart sets the `NS_CRED_HOTRELOAD` environment variable from this flag in both directions, so hot-reload is armed only when you ask for it: an existing `/etc/citrix/username`/`password` secret-as-file mount — supported long before this feature — does not turn it on by itself on upgrade. `vaultCredentials.shareWithExporter` (default `true`) mounts the same credential volume into the metrics exporter, which reads it from a fixed `/mnt/nslogin`; set it `false` if your exporter takes its credentials from a separate secret, and the chart keeps the exporter's `NS_USER`/`NS_PASSWORD` env. If you run the metrics exporter (`exporter.required=true`) and it shares the volume, also add a one-shot Vault Agent init container via `initContainers` (default `[]`). An init container is a container that Kubernetes runs to completion before it starts the other containers of the pod, so the files exist before the controller and the exporter start. This init container runs the HashiCorp Vault image (`hashicorp/vault`) with the `agent` command, so it is a Vault client, not a Vault server; it logs in to Vault with the pod's service account token. The chart does not add it for you. Give it the same image, environment, and volume mounts as the sidecar, plus the `-exit-after-auth` flag so that it writes the files once and exits, and keep the sidecar: it rewrites the files after each rotation so the controller can hot-reload them. This is needed because the exporter reads the files only once, at start-up, and the sidecar usually writes them too late; for the same reason, after each rotation, once the controller logs `Credential hot-reload: promoted`, restart the pod so that the exporter gets the new password too. For step-by-step instructions and the full list of `vaultCredentials.*` and sidecar hook variables, see [Use Vault-stored credentials](https://docs.netscaler.com/us/en/netscaler-k8s-ingress-controller/use-cases/use-vault-stored-credentials-for-cic.html).

```yaml
# only when the metrics exporter shares the credential volume
initContainers:
  - name: vault-agent-init
    image: hashicorp/vault:1.21   # the same image as the sidecar, run as a Vault Agent, not a Vault server
    args: ["agent", "-config=/etc/vault/vault-agent-config.hcl", "-exit-after-auth"]   # write the files once, then exit
    # env and volumeMounts: the same as your vault-agent sidecar in extraContainers
```

### Prerequisites

-  The [Kubernetes](https://kubernetes.io/) version should be 1.24 and above if using Kubernetes environment.
-  [Kubernetes](https://kubernetes.io/) version 1.29 or later is required to enable API Priority and Fairness (`apiPriorityAndFairness.enabled=true`).
-  The [Openshift](https://www.openshift.com) version 4.8 or later if using OpenShift platform.
-  [Openshift](https://www.openshift.com) version 4.16 or later is required to enable API Priority and Fairness (`apiPriorityAndFairness.enabled=true`).
-  The [Helm](https://helm.sh/) version 3.x or later. You can follow instruction given [here](https://github.com/netscaler/netscaler-helm-charts/blob/master/Helm_Installation_version_3.md) to install the same.
-  You determine the NS_IP IP address needed by the controller to communicate with NetScaler. The IP address might be anyone of the following depending on the type of NetScaler deployment:

   -  (Standalone appliances) NSIP - The management IP address of a standalone NetScaler appliance. For more information, see [IP Addressing in NetScaler](https://docs.netscaler.com/en-us/citrix-adc/current-release/networking/ip-addressing.html).

    -  (Appliances in High Availability mode) SNIP - The subnet IP address. For more information, see [IP Addressing in NetScaler](https://docs.netscaler.com/en-us/citrix-adc/current-release/networking/ip-addressing.html).

    -  (Appliances in Clustered mode) CLIP - The cluster management IP (CLIP) address for a clustered NetScaler deployment. For more information, see [IP addressing for a cluster](https://docs.netscaler.com/en-us/citrix-adc/current-release/clustering/cluster-overview/ip-addressing.html).

-  You have installed [Prometheus Operator](https://github.com/coreos/prometheus-operator), if you want to view the metrics of the NetScaler CPX collected by the [metrics exporter](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/metrics-visualizer#visualization-of-metrics).

-  The user name and password of the NetScaler VPX or MPX appliance used as the ingress device. The NetScaler appliance needs to have system user account (non-default) with certain privileges so that NetScaler ingress controller can configure the NetScaler VPX or MPX appliance. For instructions to create the system user account on NetScaler, see [Create System User Account for NSIC in NetScaler](#create-system-user-account-for-nsic-in-citrix-adc).

    You can pass user name and password using Kubernetes secrets. Create a Kubernetes secret for the user name and password using the following command:

    ```
       kubectl create secret generic nslogin --from-literal=username='nsic' --from-literal=password='mypassword'
    ```

#### Create system User account for NetScaler ingress controller in NetScaler

NetScaler ingress controller configures the NetScaler using a system user account of the NetScaler. The system user account should have certain privileges so that the NSIC has permission configure the following on the NetScaler:

-  Add, Delete, or View Content Switching (CS) virtual server
-  Configure CS policies and actions
-  Configure Load Balancing (LB) virtual server
-  Configure Service groups
-  Cofigure SSl certkeys
-  Configure routes
-  Configure user monitors
-  Add system file (for uploading SSL certkeys from Kubernetes)
-  Configure Virtual IP address (VIP)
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
      add cmdpolicy nsic-policy ALLOW '^(\?!shell)(\?!sftp)(\?!scp)(\?!batch)(\?!source)(\?!.*superuser)(\?!.*nsroot)(\?!install)(\?!show\s+system\s+(user|cmdPolicy|file))(\?!(set|add|rm|create|export|kill)\s+system)(\?!(unbind|bind)\s+system\s+(user|group))(\?!diff\s+ns\s+config)(\?!(set|unset|add|rm|bind|unbind|switch)\s+ns\s+partition).*|(^install\s*(wi|wf))|(^\S+\s+system\s+file)^(\?!shell)(\?!sftp)(\?!scp)(\?!batch)(\?!source)(\?!.*superuser)(\?!.*nsroot)(\?!install)(\?!show\s+system\s+(user|cmdPolicy|file))(\?!(set|add|rm|create|export|kill)\s+system)(\?!(unbind|bind)\s+system\s+(user|group))(\?!diff\s+ns\s+config)(\?!(set|unset|add|rm|bind|unbind|switch)\s+ns\s+partition).*|(^install\s*(wi|wf))|(^\S+\s+system\s+file)'
    ```

    **Note**: The system user account would have privileges based on the command policy that you define.
    The command policy mentioned in ***step 3*** is similar to the built-in `sysAdmin` command policy with another permission to upload files.

    The command policy spec provided above have already escaped special characters for easier copy pasting into the NetScaler command line.

    For configuring the command policy from NetScaler Configuration Wizard (GUI), use the below command policy spec.

    ```
      ^(?!shell)(?!sftp)(?!scp)(?!batch)(?!source)(?!.*superuser)(?!.*nsroot)(?!install)(?!show\s+system\s+(user|cmdPolicy|file))(?!(set|add|rm|create|export|kill)\s+system)(?!(unbind|bind)\s+system\s+(user|group))(?!diff\s+ns\s+config)(?!(set|unset|add|rm|bind|unbind|switch)\s+ns\s+partition).*|(^install\s*(wi|wf))|(^\S+\s+system\s+file)^(?!shell)(?!sftp)(?!scp)(?!batch)(?!source)(?!.*superuser)(?!.*nsroot)(?!install)(?!show\s+system\s+(user|cmdPolicy|file))(?!(set|add|rm|create|export|kill)\s+system)(?!(unbind|bind)\s+system\s+(user|group))(?!diff\s+ns\s+config)(?!(set|unset|add|rm|bind|unbind|switch)\s+ns\s+partition).*|(^install\s*(wi|wf))|(^\S+\s+system\s+file)
    ```

4.  Bind the policy to the system user account using the following command:

    ```
       bind system user nsic nsic-policy 0
    ```

## Installing the Chart
Add the NetScaler Ingress Controller helm chart repository using command:

```
   helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/
```

### For Kubernetes:
#### 1. NetScaler Ingress Controller
To install the chart with the release name, `my-release`, use the following command:
   ```
   helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,ingressClass[0]=<ingressClassName>
   ```

> **Note:**
>
> By default the chart installs the recommended [RBAC](https://kubernetes.io/docs/admin/authorization/rbac/) roles and role bindings.

The command deploys NetScaler ingress controller on Kubernetes cluster with the default configuration. The [configuration](#configuration) section lists the mandatory and optional parameters that you can configure during installation.

#### 2. NetScaler Ingress Controller with Exporter
[Metrics exporter](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/metrics-visualizer#visualization-of-metrics) can be deployed along with NetScaler ingress controller and collects metrics from the NetScaler instances. You can then [visualize these metrics](https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/metrics/promotheus-grafana.html) using Prometheus Operator and Grafana.

> **Note:**
> Ensure that you have installed [Prometheus Operator](https://github.com/coreos/prometheus-operator).

Use the following command for this:
   ```
   helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,ingressClass[0]=<ingressClassName>,exporter.required=true,exporter.validateCert=auto
   ```

> **Note:** `exporter.validateCert` is mandatory whenever `exporter.required=true`, and `helm upgrade` from chart 4.2.26 or earlier fails until you set it. `auto` makes the exporter validate the NetScaler certificate against its image trust store. `auto` needs exporter 1.7.0 or later, which this chart pins by default. With an older exporter image, use `nsValidateCert=true` with `nsCertSecret` (a secret holding the CA as `nsCA.pem`) and `hostAlias.ip`/`hostAlias.hostName` instead. **Upgrade impact:** with `auto`, the exporter does not connect to a NetScaler that presents its default self-signed certificate, so metrics collection stops (the exporter stays up and reports `citrixadc_probe_success 0`). Install a trusted certificate on NetScaler, or use `nsValidateCert=true` with your own CA. `no` turns validation off (not recommended).

### For Openshift:
Add the name of the service account created when the chart is deployed to the privileged Security Context Constraints of OpenShift:

   ```
   oc adm policy add-scc-to-user privileged system:serviceaccount:<namespace>:<service-account-name>
   ```

#### 1. NetScaler Ingress Controller
To install the chart with the release name, `my-release`, use the following command:
   ```
   helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,openshift=true
   ```

The command deploys NetScaler ingress controller on your Openshift cluster in the default configuration. The [configuration](#configuration) section lists the mandatory and optional parameters that you can configure during installation.

#### 2. NetScaler Ingress Controller with Exporter
[Metrics exporter](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/metrics-visualizer#visualization-of-metrics) can be deployed along with NetScaler ingress controller and collects metrics from the NetScaler instances. You can then [visualize these metrics](https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/metrics/promotheus-grafana.html) using Prometheus Operator and Grafana.

> **Note:**
> Ensure that you have installed [Prometheus Operator](https://github.com/coreos/prometheus-operator)

Use the following command for this:
   ```
   helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,openshift=true,exporter.required=true,exporter.validateCert=auto
   ```

> **Note:** `exporter.validateCert` is mandatory whenever `exporter.required=true`. See the upgrade note in the section above.

### Installed components

The following components are installed:

-  [NetScaler ingress controller](https://github.com/netscaler/netscaler-k8s-ingress-controller)
-  [Exporter](https://github.com/netscaler/netscaler-adc-metrics-exporter) (if enabled)

## Configuration for ServiceGraph:
   If NetScaler VPX/MPX need to send data to the NetScaler ADM to bring up the servicegraph, then the below steps can be followed to install NetScaler ingress controller for NetScaler VPX/MPX. NetScaler ingress controller configures NetScaler VPX/MPX with the configuration required for servicegraph.

   1. Create secret using NetScaler VPX credentials, which will be used by NetScaler ingress controller for configuring NetScaler VPX/MPX:

	kubectl create secret generic nslogin --from-literal=username='nsic' --from-literal=password='mypassword'

   2. Deploy NetScaler ingress controller using helm command:

	helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,nsVIP=<NSVIP>,license.accept=yes,adcCredentialSecret=<Secret-of-NetScaler-credentials>,analyticsConfig.required=true,analyticsConfig.timeseries.metrics.enable=true,analyticsConfig.timeseries.port=5563,analyticsConfig.distributedTracing.enable=true,analyticsConfig.transactions.enable=true,analyticsConfig.transactions.port=5557,analyticsConfig.endpoint.metrics.service=<ADM-Agent-IP>

> **Note:**
> If container agent is being used here for NetScaler ADM, please provide `podIP` of container agent in the `analyticsConfig.endpoint.metrics.service` parameter.

## CRDs configuration

CRDs will be installed when we install NetScaler ingress controller via Helm automatically if CRDs are not installed in cluster already. If you wish to skip the CRD installation step, you can pass the --skip-crds flag. For more information about this option in Helm please see [this](https://helm.sh/docs/chart_best_practices/custom_resource_definitions/).

There are a few examples of how to use these CRDs, which are placed in the folder: [Example-CRDs](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds). Refer to them and install as needed, using the following command:
```kubectl create -f <crd-example.yaml>```

### Details of the supported CRDs:

#### authpolicies CRD:

Authentication policies are used to enforce access restrictions to resources hosted by an application or an API server.

NetScaler provides a Kubernetes CustomResourceDefinitions (CRDs) called the [Auth CRD](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/crd/auth) that you can use with the NetScaler ingress controller to define authentication policies on the ingress NetScaler.

Example file: [auth_example.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/auth_example.yaml)

#### continuousdeployments CRD  for canary:

Canary release is a technique to reduce the risk of introducing a new software version in production by first rolling out the change to a small subset of users. After user validation, the application is rolled out to the larger set of users. NetScaler-Integrated [Canary Deployment solution](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/crd/canary) stitches together all components of continuous delivery (CD) and makes canary deployment easier for the application developers.

#### httproutes and listeners CRDs for contentrouting:

[Content Routing (CR)](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/crd/contentrouting) is the execution of defined rules that determine the placement and configuration of network traffic between users and web applications, based on the content being sent. For example, a pattern in the URL or header fields of the request.

Example files: [HTTPRoute_crd.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/HTTPRoute_crd.yaml), [Listener_crd.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/Listener_crd.yaml)

#### ratelimits CRD:

In a Kubernetes deployment, you can [rate limit the requests](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/crd/ratelimit) to the resources on the back end server or services using rate limiting feature provided by the ingress NetScaler.

Example files: [ratelimit-example1.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/ratelimit-example1.yaml), [ratelimit-example2.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/ratelimit-example2.yaml)

#### vips CRD:

NetScaler provides a CustomResourceDefinitions (CRD) called [VIP](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/crd/vip) for asynchronous communication between the IPAM controller and NetScaler ingress controller.

The IPAM controller is provided by NetScaler for IP address management. It allocates IP address to the service from a defined IP address range. The NetScaler ingress controller configures the IP address allocated to the service as virtual IP (VIP) in NetScaler ADX VPX. And, the service is exposed using the IP address.

When a new service is created, the NetScaler ingress controller creates a CRD object for the service with an empty IP address field. The IPAM Controller listens to addition, deletion, or modification of the CRD and updates it with an IP address to the CRD. Once the CRD object is updated, the NetScaler ingress controller automatically configures NetScaler-specfic configuration in the tier-1 NetScaler VPX.

#### rewritepolicies CRD:

In kubernetes environment, to deploy specific layer 7 policies to handle scenarios such as, redirecting HTTP traffic to a specific URL, blocking a set of IP addresses to mitigate DDoS attacks, imposing HTTP to HTTPS and so on, requires you to add appropriate libraries within the microservices and manually configure the policies. Instead, you can use the [Rewrite and Responder features](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/crd/rewrite-policy/rewrite-responder-policies-deployment.yaml) provided by the Ingress NetScaler device to deploy these policies.

Example files: [target-url-rewrite.yaml](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/simplified-deployment-usecases/CRDs/rewrite.md#url-manipulation)

#### wafs CRD:

[WAF CRD](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/crds/waf.md) can be used to configure the web application firewall policies with the NetScaler ingress controller on the NetScaler VPX, MPX, SDX, and CPX. The WAF CRD enables communication between the NetScaler ingress controller and NetScaler for enforcing web application firewall policies.

In a Kubernetes deployment, you can enforce a web application firewall policy to protect the server using the WAF CRD. For more information about web application firewall, see [Web application security](https://docs.netscaler.com/en-us/citrix-adc/current-release/application-firewall/introduction-to-citrix-web-app-firewall.html).

Example files: [wafhtmlxsssql.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/wafhtmlxsssql.yaml)

#### apigateway CRD:

API Gateway CRD is used to configure gitops framework on NetScaler API gateway. This solution enables NetScaler ingress controller to generate API gateway configurations out of Open API Specification documents checked in to git repository by API developers and designers.

Example files: [api-gateway-crd-instance.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/api-gateway-crd-instance.yaml)
#### bots CRD:

[BOT CRD](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/crds/bot.md) You can use Bot CRDs to configure the bot management policies with the NetScaler ingress controller on the NetScaler VPX. The Bot custom resource definition enables communication between the NetScaler ingress controller and NetScaler for enforcing bot management policies.

In a Kubernetes deployment, you can enforce bot management policy on therequests and responses from and to the server using the Bot CRDs. For more information on security vulnerabilities, see [Bot Detection](https://docs.netscaler.com/en-us/citrix-adc/current-release/bot-management/bot-detection.html).

Example files: [botallowlist.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/botallowlist.yaml)

#### CORS CRD:

[CORS CRD](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/crds/cors.md) Cross-origin resource sharing (CORS) is a mechanism allows a web application running under one domain to securely access resources in another domain. You can configure CORS policies on NetScaler using NetScaler ingress controller to allow one domain (the origin domain) to call APIs in another domain. For more information, see the [cross-origin resource sharing CRD](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/crds/cors.md) documentation.

Example files: [cors-crd.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/corspolicy-example.yaml)

#### APPQOE CRD:

[APPQOE CRD](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/crds/appqoe.md) When a NetScaler appliance receives an HTTP request and forwards it to a back-end server, sometimes there may be connection failures with the back-end server. You can configure the request-retry feature on NetScaler to forward the request to the next available server, instead of sending the reset to the client. Hence, the client saves round trip time when NetScaler initiates the same request to the next available service.
For more information, see the AppQoE support documentation. [Appqoe resource sharing CRD](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/crds/appqoe.md) documentation.

Example files: [appqoe-crd.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/appqoe_example.yaml)

#### WILDCARDDNS CRD:

[WILDCARDDNS CRD](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/crds/wildcarddns.md) Wildcard DNS domains are used to handle requests for nonexistent domains and subdomains. In a zone, use wildcard domains to redirect queries for all nonexistent domains or subdomains to a particular server, instead of creating a separate Resource Record (RR) for each domain. The most common use of a wildcard DNS domain is to create a zone that can be used to forward mail from the internet to some other mail system.
For more information, see the Wild card DNS domains support documentation. [Wildcard DNS Entry CRD](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/crds/wildcarddns.md) documentation.

Example files: [wildcarddns-crd.yaml](https://github.com/netscaler/netscaler-helm-charts/tree/master/example-crds/wildcarddns-example.yaml)

### Tolerations

Taints are applied on cluster nodes whereas tolerations are applied on pods. Tolerations enable pods to be scheduled on node with matching taints. For more information see [Taints and Tolerations in Kubernetes](https://kubernetes.io/docs/concepts/scheduling-eviction/taint-and-toleration/).

Toleration can be applied to NetScaler ingress controller pod using `tolerations` argument while deploying NSIC using helm chart. This argument takes list of tolerations that user need to apply on the NSIC pods.

For example, following command can be used to apply toleration on the NSIC pod:

```
helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,tolerations[0].key=<toleration-key>,tolerations[0].value=<toleration-value>,tolerations[0].operator=<toleration-operator>,tolerations[0].effect=<toleration-effect>
```

Here tolerations[0].key, tolerations[0].value and tolerations[0].effect are the key, value and effect that was used while tainting the node.
Effect represents what should happen to the pod if the pod don't have any matching toleration. It can have values `NoSchedule`, `NoExecute` and `PreferNoSchedule`.
Operator represents the operation to be used for key and value comparison between taint and tolerations. It can have values `Exists` and `Equal`. The default value for operator is `Equal`.

### Resource Quotas
There are various use-cases when resource quotas are configured on the Kubernetes cluster. If quota is enabled in a namespace for compute resources like cpu and memory, users must specify requests or limits for those values; otherwise, the quota system may reject pod creation. The resource quotas for the NSIC containers can be provided explicitly in the helm chart.

To set requests and limits for the NSIC container, use the variables `resources.requests` and `resources.limits` respectively.

Below is an example of the helm command that configures
- For NSIC container:
```
  CPU request for 500milli CPUs
  CPU limit at 1000m
  Memory request for 512M
  Memory limit at 1000M
```
```
helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,nsVIP=<NSVIP>,license.accept=yes,adcCredentialSecret=<Secret-of-NetScaler-credentials>,resources.requests.cpu=500m,resources.requests.memory=512Mi --set resources.limits.cpu=1000m,resources.limits.memory=1000Mi
```

#### Analytics Configuration required for export of metrics to Prometheus

If NetScaler VPX needs to send data to Prometheus directly without an exporter resource in between, then the below steps can be followed to install NetScaler ingress controller for NetScaler VPX. NSIC configures NetScaler VPX with the configuration required.

1. Deploy NetScaler ingress controller using helm command:

```
helm repo add netscaler https://netscaler.github.io/netscaler-helm-charts/

helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,analyticsConfig.required=true,analyticsConfig.timeseries.metrics.enable=true,analyticsConfig.timeseries.port=5563,analyticsConfig.timeseries.metrics.mode=prometheus,analyticsConfig.timeseries.metrics.enableNativeScrape=true
```

2. For the NetScaler VPX to scrape using Prometheus, we need to create a system user with read only access. For more details on the user creation, refer [here](https://docs.netscaler.com/en-us/citrix-adc/current-release/observability/prometheus-integration#configure-read-only-prometheus-access-for-a-non-super-user)

3. To setup Prometheus in order to scrape natively from NetScaler VPX, a new scrape job is required to be added under scrape_configs in the prometheus [configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/). A sample of the Prometheus job is given [here](https://docs.netscaler.com/en-us/citrix-adc/current-release/observability/prometheus-integration#prometheus-configuration)

> **Note:**
>
> For more details on Prometheus integration, please refer to [this](https://docs.netscaler.com/en-us/citrix-adc/current-release/observability/prometheus-integration)

### Configuration

The following table lists the mandatory and optional parameters that you can configure during installation:

| Parameters | Mandatory or Optional | Default value | Description |
| --------- | --------------------- | ------------- | ----------- |
| license.accept | Mandatory | no | Set `yes` to accept the NSIC end user license agreement. |
| imageRegistry                   | Mandatory  |  `quay.io`               |  The NetScaler ingress controller image registry             |  
| imageRepository                 | Mandatory  |  `netscaler/netscaler-k8s-ingress-controller`              |   The NetScaler ingress controller image repository             | 
| imageTag                  | Mandatory  |  `4.4.2`                |   The NetScaler ingress controller image tag            | 
| pullPolicy | Mandatory | IfNotPresent | The NSIC image pull policy. |
| imagePullSecrets | Optional | N/A | Provide list of Kubernetes secrets to be used for pulling the images from a private Docker registry or repository. For more information on how to create this secret please see [Pull an Image from a Private Registry](https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/). |
| nameOverride | Optional | N/A | String to partially override deployment fullname template with a string (will prepend the release name) |
| fullnameOverride | Optional | N/A | String to fully override deployment fullname template with a string |
| resources | Optional | {} |	CPU/Memory resource requests/limits for NetScaler Ingress Controller container |
| adcCredentialSecret | Mandatory unless `vaultCredentials.enabled` and `vaultCredentials.suppressEnvCredentials` are true (with `exporter.required`, `vaultCredentials.shareWithExporter` must also be true) | N/A | The secret key to log on to the NetScaler VPX or MPX. For information on how to create the secret keys, see [Prerequisites](#prerequistes). |
| secretStore.enabled | Optional | False | Set to "True" for deploying other Secret Provider classes  |
| secretStore.username | Optional | N/A | if `secretStore.enabled`, `username` of NetScaler will be fetched from the Secret Provider  |
| secretStore.password | Optional | N/A | if `secretStore.enabled`, `password` of NetScaler will be fetched from the Secret Provider  |
| vaultCredentials.enabled | Optional | false | Read the NetScaler credentials from files that a Vault Agent sidecar, added via `extraContainers`, writes under `vaultCredentials.mountPath`, and hot-reload them when they rotate. See [NetScaler credential hot-reload with HashiCorp Vault](#netscaler-credential-hot-reload-with-hashicorp-vault). |
| vaultCredentials.mountPath | Optional | /etc/citrix | Where the shared in-memory credential volume (`citrix-creds`) is mounted in the NSIC container. Your sidecar mounts the same volume and writes the `username` and `password` files there. |
| vaultCredentials.credentialWaitSeconds | Optional | 120 | Seconds NSIC waits at start-up for the credential files before it fails. `0` means no wait. |
| vaultCredentials.suppressEnvCredentials | Optional | true | With `vaultCredentials.enabled`, leave out the `NS_USER`/`NS_PASSWORD` env of the NSIC container, so NSIC uses only the files. Set to `false` to keep that env as a start-up fallback. |
| vaultCredentials.shareWithExporter | Optional | true | With `vaultCredentials.enabled` and `exporter.required`, also mount the credential volume into the metrics exporter at the fixed path `/mnt/nslogin`. When `suppressEnvCredentials` is also true, the exporter's `NS_USER`/`NS_PASSWORD` env is left out too. Set to `false` if the exporter takes its credentials from a separate secret. |
| nsIP | Mandatory | N/A | The IP address of the NetScaler device. For details, see [Prerequisites](#prerequistes). |
| nsVIP | Optional | N/A | The Virtual IP address on the NetScaler device. |
| nsSNIPS | Optional | N/A | The list of subnet IPAddresses on the NetScaler device, which will be used to create PBR Routes instead of Static Routes [PBR support](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/docs/how-to/pbr.md) |
| netprofileParams | Optional | {} | Settings for the netprofile that NSIC creates for PBR (`<prefix>pbr_netprof` with nodeWatch=true and nsSNIPS, or `cnc-<clusterName>_netprof` with nsncPbr and clusterName). See [Netprofile settings for PBR](#netprofile-settings-for-pbr). |
| nsPort | Optional | 443 | The port used by NSIC to communicate with NetScaler. You can use port 80 for HTTP. This configures the NSIC container only: the metrics exporter sidecar always uses port 443 and does not follow this setting. |
| nsProtocol | Optional | HTTPS | The protocol used by NSIC to communicate with NetScaler. You can also use HTTP on port 80 (not recommended). This configures the NSIC container only: the metrics exporter sidecar always uses HTTPS on port 443 and does not follow this setting. |
| nsEnableLabel | Optional | True | Set to true for plotting Servicegraph. Ensure `analyticsConfig` are set.  |
| nitroReadTimeout | Optional | 20 | The nitro Read timeout in seconds, defaults to 20 |
| haResync.probeFrequency | Optional | 10 | HA state poll interval in seconds, 1-300. Sets `NS_PROBE_FREQUENCY`. |
| haResync.enabled | Optional | yes | HA config-loss resync on or off. `no`, `false`, `off` or `n` (any case) turns it off; any other value turns it on. Sets `NS_HA_RESYNC`. While it is on, the chart creates the ConfigMap `<fullname>-ha-resync-state` (for example `my-release-netscaler-ingress-controller-ha-resync-state`) where the controller keeps its HA state, passes its name in `HA_DURABLE_CM_NAME`, and adds a Role and RoleBinding `<fullname>-ha-resync` that allow only get and patch on that ConfigMap. The ConfigMap is kept on `helm uninstall` and when you turn the feature off; delete it with `kubectl delete configmap` for a full cleanup. `helm upgrade --force` replaces it and clears the saved state. If you manage RBAC yourself (`createClusterRoleAndBinding: false`), grant the controller service account get and patch on that ConfigMap. Every `haResync` key is optional: leave it blank to use the controller default shown in the Default column; a value set in the NSIC ConfigMap takes precedence. |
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
| jsonLog | Optional | false | Set this argument to true if log messages are required in JSON format |   
| nsConfigDnsRec | Optional | false | To enable/disable DNS address Record addition in NetScaler through Ingress |
| nsSvcLbDnsRec | Optional | false | To enable/disable DNS address Record addition in NetScaler through Type Load Balancer Service |
| nsDnsNameserver | Optional | N/A | To add DNS Nameservers in NetScaler |
| optimizeEndpointBinding | Optional | false | To enable/disable binding of backend endpoints to servicegroup in a single API-call. Recommended when endpoints(pods) per application are large in number. Applicable only for NetScaler Version >=13.0-45.7  |
| kubernetesURL | Optional | N/A | The kube-apiserver url that NSIC uses to register the events. If the value is not specified, NSIC uses the [internal kube-apiserver IP address](https://kubernetes.io/docs/tasks/access-application-cluster/access-cluster/#accessing-the-api-from-a-pod). |
| clusterName | Optional | N/A | The unique identifier of the kubernetes cluster on which the NSIC is deployed. This variable should be same as the clusterName in case of GSLB and Node Controller. |
| ingressClass | Optional | N/A | If multiple ingress load balancers are used to load balance different ingress resources. You can use this parameter to specify NSIC to configure NetScaler associated with specific ingress class. For more information on Ingress class, see [Ingress class support](https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/configure/ingress-classes/). For Kubernetes version >= 1.19, this will create an IngressClass object with the name specified here |
| setAsDefaultIngressClass | Optional | False | Set the IngressClass object as default ingress class. New Ingresses without an "ingressClassName" field specified will be assigned the class specified in ingressClass. Applicable only for kubernetes versions >= 1.19 |
| serviceClass | Optional | N/A | By Default ingress controller configures all TypeLB Service on the NetScaler. You can use this parameter to finetune this behavior by specifing NSIC to only configure TypeLB Service with specific service class. For more information on Service class, see [Service class support]( https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/configure/service-classes/). |
| nodeWatch | Optional | false | Use the argument if you want to automatically configure network route from the Ingress NetScaler VPX or MPX to the pods in the Kubernetes cluster. For more information, see [Automatically configure route on the NetScaler instance](https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/network/staticrouting/#automatically-configure-route-on-the-citrix-adc-instance). |
| nodeWatchLabelSelector | Optional | `{}` | Label selector (key/value map) that filters which Kubernetes nodes `nodeWatch` programs routes for on the NetScaler. When empty (default `{}`), routes are programmed for all nodes — current behavior is preserved. When non-empty, only nodes whose labels match every key/value pair in the selector have their routes programmed; all other nodes (for example Windows worker nodes in OpenShift clusters that do not expose a usable podCIDR) are skipped. Takes effect only when `nodeWatch` is true. Example: `nodeWatchLabelSelector: {kubernetes.io/os: linux}`. **Distinct from `nodeLabels`** (env var `NODE_LABELS`), which scopes the node watch stream for BGP route advertisement — the two settings serve different purposes and are independent. Also distinct from the chart's pod-scheduling `nodeSelector`, which controls where the NSIC pod itself runs. |
| nsncPbr | Optional | False | Use this argument to inform NSIC that NetScaler Node Controller(NSNC) is configuring Policy Based Routes(PBR) on the NetScaler. For more information, see [NSNC-PBR-SUPPORT](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/network/pbr.md#configure-pbr-using-the-citrix-node-controller) |
| defaultSSLCertSecret | Optional | N/A | Provide Kubernetes secret name that needs to be used as a default non-SNI certificate in NetScaler. |
| defaultSSLSNICertSecret | Optional | N/A | Provide Kubernetes secret name that needs to be used as a default SNI certificate in NetScaler. |
| podIPsforServiceGroupMembers | Optional | False |  By default NetScaler Ingress Controller will add NodeIP and NodePort as service group members while configuring type LoadBalancer Services and NodePort services. This variable if set to `True` will change the behaviour to add pod IP and Pod port instead of nodeIP and nodePort. Users can set this to `True` if there is a route between NetScaler and K8s clusters internal pods either using feature-node-watch argument or using NetScaler Node Controller. |
| ignoreNodeExternalIP | Optional | False | While adding NodeIP, as Service group members for type LoadBalancer services or NodePort services, NetScaler Ingress Controller has a selection criteria whereas it choose Node ExternalIP if available and Node InternalIP, if Node ExternalIP is not present. But some users may want to use Node InternalIP over Node ExternalIP even if Node ExternalIP is present. If this variable is set to `True`, then it prioritises the Node Internal IP to be used for service group members even if node ExternalIP is present |
| nsHTTP2ServerSide | Optional | OFF | Set this argument to `ON` for enabling HTTP2 for NetScaler service group configurations. |
| nsCookieVersion | Optional | 0 | Specify the persistence cookie version (0 or 1). |
| profileSslFrontend | Optional | N/A | Specify the frontend SSL profile. For Details see [Configuration using FRONTEND_SSL_PROFILE](https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/configure/profiles.html#global-front-end-profile-configuration-using-configmap-variables) |
| profileTcpFrontend | Optional | N/A | Specify the frontend TCP profile. For Details see [Configuration using FRONTEND_TCP_PROFILE](https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/configure/profiles.html#global-front-end-profile-configuration-using-configmap-variables) |
| profileHttpFrontend | Optional | N/A | Specify the frontend HTTP profile. For Details see [Configuration using FRONTEND_HTTP_PROFILE](https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/configure/profiles.html#global-front-end-profile-configuration-using-configmap-variables) |
| ipam | Optional | False | Set this argument if you want to use the IPAM controller to automatically allocate an IP address to the service of type LoadBalancer. |
| disableAPIServerCertVerify | Optional | False | Set this parameter to True for disabling API Server certificate verification. |
| logProxy | Optional | N/A | Provide Elasticsearch or Kafka or Zipkin endpoint for NetScaler observability exporter. |
| entityPrefix | Optional | k8s | The prefix for the resources on the NetScaler VPX/MPX. |
| multiClusterPrefix | Optional | mc | The prefix for the shared resources on the NetScaler VPX/MPX for multicluster ingress feature. Ingress Controllers that are collaboratively sharing the csvserver IP should be configured with same value for multiclusterPrefix. For more information see [this](https://docs.netscaler.com/en-us/netscaler-k8s-ingress-controller/deploy/multicluster-ingress) |
| updateIngressStatus | Optional | True | Set this argurment if `Status.LoadBalancer.Ingress` field of the Ingress resources managed by the NetScaler ingress controller needs to be updated with allocated IP addresses. For more information see [this](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/configure/ingress-classes.md#updating-the-ingress-status-for-the-ingress-resources-with-the-specified-ip-address). |
| updateServiceStatus | Optional | True | Controls whether the NetScaler LoadBalancer VIP is published into the `status.loadBalancer.ingress` field (the `EXTERNAL-IP` column) of a type `LoadBalancer` service managed by the NetScaler ingress controller. Set it to `False` in clusters where the CNI (for example OVN-Kubernetes) short-circuits in-cluster traffic destined to that address straight to the backend pod instead of sending it to the NetScaler. Requires a NetScaler ingress controller image of 4.3.x or later; on an older image the argument is silently ignored. See [Disabling the service status update](#disabling-the-service-status-update) for the side effects. |
| clearStaleServiceStatus | Optional | False | One-time cleanup, performed at controller startup, of a service status entry that this controller published before `updateServiceStatus` was set to `False`. Migration aid only, and it must be combined with `updateServiceStatus: False` -- on its own it does nothing, because the retraction is reachable only on the code path taken when publication is off. Each service is retracted at most once per controller run: if another writer republishes the address the controller leaves it alone rather than patching against it. Setting both values also switches the Deployment to `strategy: Recreate`, so the rollout has a brief gap with no controller running. Set it back to `False` once the retraction has taken place. |
| routeLabels | Optional | proxy in (<Release name of helm chart>) | You can use this parameter to provide the route labels selectors to be used by NetScaler Ingress Controller for routeSharding in OpenShift cluster. |
| namespaceLabels | Optional | N/A | You can use this parameter to provide the namespace labels selectors to be used by NetScaler Ingress Controller for routeSharding in OpenShift cluster. |
| podAnnotations | Optional | N/A | Map of annotations to add to the pods. |
| affinity | Optional | N/A | Affinity labels for pod assignment. |
| exporter.required | Optional | false | Use the argument, if you want to run the [Exporter for NetScaler Stats](https://github.com/netscaler/netscaler-adc-metrics-exporter) along with NSIC to pull metrics for the NetScaler VPX or MPX. The exporter always reaches the NetScaler over HTTPS on port 443. That target is fixed in the chart and is deliberately not derived from `nsPort`/`nsProtocol`, which configure the NSIC container only. A NetScaler that does not serve NITRO over TLS on port 443 cannot be scraped by this sidecar; the exporter stays up and reports `citrixadc_probe_success 0` for it.|
| exporter.imageRegistry                   | Optional  |  `quay.io`               |  The Exporter for NetScaler Stats image registry             |  
| exporter.imageRepository                 | Optional  |  `netscaler/netscaler-adc-metrics-exporter`              |   The Exporter for NetScaler Stats image repository             | 
| exporter.imageTag                  | Optional  |  `1.7.0`               |  The Exporter for NetScaler Stats image tag. `exporter.validateCert` needs `1.7.0` or later.            | 
| exporter.pullPolicy | Optional | IfNotPresent | The Exporter image pull policy. |
| exporter.validateCert | Mandatory when `exporter.required` is true and `nsValidateCert` is false | "" | Accepted values: `auto`, `yes`, `true`, `y`, `on`, `1` make the exporter validate the NetScaler certificate against its image trust store; `no`, `false`, `n`, `off`, `0` turn validation off (not recommended). Any other value, or leaving it unset, fails `helm install`/`helm upgrade` with an explanatory error. Needs exporter `1.7.0` or later, which this chart pins by default; with an older image, use `nsValidateCert=true` instead. Ignored (forced to `yes`, with `NS_CACERT_PATH` set) when `nsValidateCert` is true. |
| exporter.ports.containerPort | Optional | 8888 | The Exporter container port. |
| exporter.resources | Optional | {} |	CPU/Memory resource requests/limits for Metrics exporter container |
| exporter.extraVolumeMounts  |  Optional |  [] |  Specify the Additional VolumeMounts to be mounted in Exporter container. Specify the volumes in `extraVolumes`  |
| exporter.serviceMonitorExtraLabels | Optional |  | Extra labels for service monitor whem NetScaler-adc-metrics-exporter is enabled. |
| openshift | Optional | false | Set this argument if OpenShift environment is being used. |
| disableOpenshiftRoutes | Optional | false | By default Openshift routes are processed in openshift environment, this variable can be used to disable Ingress controller processing the openshift routes. |
| nodeSelector.key | Optional | N/A | Node label key to be used for nodeSelector option in NSIC deployment. |
| nodeSelector.value | Optional | N/A | Node label value to be used for nodeSelector option in NSIC deployment. |
| tolerations | Optional | N/A | Specify the tolerations for the NSIC deployment. |
| analyticsConfig.required | Mandatory | false | Set this to true if you want to configure NetScaler to send metrics and transaction records to analytics . |
| analyticsConfig.distributedTracing.enable | Optional | false | Set this value to true to enable OpenTracing in NetScaler. |
| analyticsConfig.distributedTracing.samplingrate | Optional | 100 | Specifies the OpenTracing sampling rate in percentage. |
| analyticsConfig.endpoint.metrics.service | Optional | N/A | Set this value as the IP address or DNS address of the  analytics server. Format: servicename.namespace, servicename.namespace.svc.cluster.local, namespace/servicename *** This value replaces the analyticsConfig.endpoint.server value used earlier. *** |
| analyticsConfig.endpoint.transactions.service | Optional | N/A | Set this value as the IP address or service name with namespace of the analytics service deployed in k8s environment. Format: namespace/servicename *** This value replaces the analyticsConfig.endpoint.service value used earlier. *** |
| analyticsConfig.timeseries.port | Optional | 30002 | Specify the port used to expose analytics service outside cluster for timeseries endpoint. |
| analyticsConfig.timeseries.metrics.enable | Optional | False | Set this value to true to enable sending metrics from NetScaler. |
| analyticsConfig.timeseries.metrics.mode | Optional | avro |  Specifies the mode of metric endpoint. |
| analyticsConfig.timeseries.metrics.exportFrequency | Optional | 30 |  Specifies the time interval for exporting time-series data. Possible values range from 30 to 300 seconds. |
| analyticsConfig.timeseries.metrics.schemaFile | Optional | schema.json |  Specifies the name of a schema file with the required Netscaler counters to be added and configured for metricscollector to export. A reference schema file reference_schema.json with all the supported counters is also available under the path /var/metrics_conf/. This schema file can be used as a reference to build a custom list of counters. |
| analyticsConfig.timeseries.metrics.enableNativeScrape | Optional | false |  Set this value to true for native export of metrics. |
| analyticsConfig.timeseries.auditlogs.enable | Optional | false | Set this value to true to export audit log data from NetScaler. |
| analyticsConfig.timeseries.events.enable | Optional | false | Set this value to true to export events from the NetScaler. |
| analyticsConfig.transactions.enable | Optional | false | Set this value to true to export transactions from NetScaler. |
| analyticsConfig.transactions.port | Optional | 30001 | Specify the port used to expose analytics service outside cluster for transaction endpoint. |
| nsLbHashAlgo.required | Optional | false | Set this value to set the LB consistent hashing Algorithm |
| nsLbHashAlgo.hashFingers | Optional | 256 | Specifies the number of fingers to be used for hashing algorithm. Possible values are from 1 to 1024, Default value is 256 |
| nsLbHashAlgo.hashAlgorithm | Optional | 'default' | Specifies the supported algorithm. Supported algorithms are "default", "jarh", "prac", Default value is 'default' |
| extraVolumeMounts  |  Optional |  [] |  Specify the Additional VolumeMounts to be mounted in NSIC container  |
| extraVolumes  |  Optional |  [] |  Specify the Additional Volumes for additional volumeMounts  |
| initContainers | Optional | [] | Init containers to add to the pod. Kubernetes runs them to completion before it starts the other containers. When the metrics exporter shares the Vault credential volume, add a one-shot Vault Agent here (see the Vault section above). |
| extraContainers | Optional | [] | Extra containers to add to the pod, for example a Vault Agent sidecar that writes the credential files. |
| extraEnv | Optional | [] | Extra environment variables to add to the NSIC container. |
| rbacRole  | Optional |  false  |  To deploy NSIC with RBAC Role set rbacRole=true; by default NSIC gets installed with RBAC ClusterRole(rbacRole=false) |
| watchNamespaces | Optional | [] | Namespace list mode: NSIC watches only these namespaces (and the release namespace), for example `{team-a,team-b}`. Every listed namespace must exist. Cannot be combined with rbacRole. See "Namespace list mode (watchNamespaces)". |
| nodeLabels | Optional | "" |  If there are pods on nodes in the nodes with this nodeLabels, NSIC will configure NetScaler to advertises the VIP using BGP |
| bgpAdvertisement | Optional | False  | To advertise VIP using BGP from NetScaler |
| enableLivenessProbe | Optional | True | Enable LivenessProbes settings for NetScaler Ingress Controller |
| enableReadinessProbe | Optional | True | Enable LivenessProbes settings for NetScaler Ingress Controller |
| readinessProbe | Optional | exec cat /tmp/readiness; initialDelaySeconds: 50, periodSeconds: 60, failureThreshold: 3, successThreshold: 1 | Set readinessProbe settings for NetScaler Ingress Controller |
| livenessProbe | Optional | exec: passes while the controller updated $LIVENESS_FILE_PATH in the last 60 seconds; initialDelaySeconds: 50, periodSeconds: 60, failureThreshold: 3, successThreshold: 1 | Set livenessProbe settings for NetScaler Ingress Controller |
| serviceAccount.create | Mandatory | true | Create serviceAccount for NetScaler Ingress Controller |
| serviceAccount.tokenExpirationSeconds | Mandatory | 31536000 | Time in seconds when the token of serviceAccount get expired |
| serviceAccount.name | Optional | "" | Name of the ServiceAccount for the NetScaler Ingress Controller. If you want to use a ServiceAccount that you have already created and manage yourself, specify its name here and set serviceAccount.create to false. |
| createClusterRoleAndBinding | Mandatory | true | If you want to use a ClusterRole and Cluster Role Binding that you have already created and manage yourself then set to false. Please make sure you have bound the serviceaccount with the cluster role properly.  |
| nsValidateCert | Optional | false | Set to true if NetScaler Certificate validation is required. This applies to both the NSIC container and the metrics exporter container: both mount `nsCertSecret` (which must contain the CA certificate under the key `nsCA.pem`) at `/etc/cacerts` and require `hostAlias` plus an `nsIP` that matches the hostname in the NetScaler certificate. For the exporter this sets `NS_VALIDATE_CERT=yes` and `NS_CACERT_PATH`, which every exporter image honours, and it overrides `exporter.validateCert`. On exporter images older than `1.7.0` this is the only way to make the exporter actually validate the NetScaler certificate. Please refer [this](https://docs.netscaler.com/us/en/netscaler-k8s-ingress-controller/configure/certificate-management/adc-certificate-validation.html) for more info.  |
| nsCertSecret | Mandatory when nsValidateCert is true | "" | Kubernetes Secret created for the CA certificate of NetScaler. Please refer [this](https://docs.netscaler.com/us/en/netscaler-k8s-ingress-controller/configure/certificate-management/adc-certificate-validation.html) for more info.  |
| hostAlias.ip | Mandatory when nsValidateCert is true | "" | Management IP of NetScaler. Please refer [this](https://docs.netscaler.com/us/en/netscaler-k8s-ingress-controller/configure/certificate-management/adc-certificate-validation.html) for more info.  |
| hostAlias.hostName | Mandatory when nsValidateCert is true | "" | HostName set on the NetScaler. Please refer [this](https://docs.netscaler.com/us/en/netscaler-k8s-ingress-controller/configure/certificate-management/adc-certificate-validation.html) for more info.  |
| certBundle | Optional | false |When set to true this will bind certificate key bundle in frontend vservers. Please refer [this](https://docs.netscaler.com/en-us/citrix-adc/current-release/ssl/ssl-certificates/install-link-and-update-certificates.html#support-for-ssl-certificate-key-bundle).
| zeroDowntimeCertRotation | Optional | false | When set to true, a renewed TLS secret is applied to the same certificate key in place, so the certificate is never unbound during renewal (zero-downtime certificate rotation). A malformed, mismatched or refused renewal always keeps the currently bound certificate, whatever this setting.
| apiPriorityAndFairness.enabled | Optional | false | Enable API Priority and Fairness flow control for the controller's API server requests. Creates a PriorityLevelConfiguration and FlowSchema. |
| apiPriorityAndFairness.priorityLevelConfiguration.nominalConcurrencyShares | Optional | 40 | Relative weight of this priority level vs other levels (default workload gets 30). |
| apiPriorityAndFairness.priorityLevelConfiguration.lendablePercent | Optional | 25 | Percentage of seats that can be lent to other priority levels when idle. |
| apiPriorityAndFairness.priorityLevelConfiguration.limitResponse.type | Optional | Queue | Type of limit response. |
| apiPriorityAndFairness.priorityLevelConfiguration.limitResponse.queuing.queues | Optional | 16 | Number of shuffle-sharded queues. |
| apiPriorityAndFairness.priorityLevelConfiguration.limitResponse.queuing.handSize | Optional | 4 | Spread factor per flow. |
| apiPriorityAndFairness.priorityLevelConfiguration.limitResponse.queuing.queueLengthLimit | Optional | 50 | Max pending requests per queue. |
| apiPriorityAndFairness.flowSchema.matchingPrecedence | Optional | 1000 | Matching precedence for the FlowSchema (lower = higher priority; system uses 0-999). |
| apiPriorityAndFairness.flowSchema.distinguisherMethod.type | Optional | ByNamespace | Method to distinguish flows. Supported values: ByNamespace, ByUser. |


Alternatively, you can define a YAML file with the values for the parameters and pass the values while installing the chart.

For example:
   ```
   helm install my-release netscaler/netscaler-ingress-controller -f values.yaml
   ```

> **Tip:**
>
> The [values.yaml](https://github.com/netscaler/netscaler-helm-charts/blob/master/netscaler-ingress-controller/values.yaml) contains the default values of the parameters.

> **Note:**
>
> Please provide frontend-ip (VIP) in your application ingress yaml file. For more info refer [this](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/configure/annotations.md).

## Route Addition in MPX/VPX
For seamless functioning of services deployed in the Kubernetes cluster, it is essential that Ingress NetScaler device should be able to reach the underlying overlay network over which Pods are running.
`feature-node-watch` knob of NetScaler Ingress Controller can be used for automatic route configuration on NetScaler towards the pod network. Refer [Static Route Configuration](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/network/staticrouting.md) for further details regarding the same.
By default, `feature-node-watch` is false. It needs to be explicitly set to true if auto route configuration is required.

This can also be achieved by deploying [NetScaler Node Controller](https://github.com/netscaler/netscaler-k8s-node-controller).

If your deployment uses one single NetScaler Device to loadbalance between multiple k8s clusters, there is a possibilty of CNI subnets to overlap, causing the above mentioned static routing to fail due to route conflicts. In such deployments [Policy Based Routing(PBR)] ( https://docs.netscaler.com/en-us/citrix-adc/current-release/networking/ip-routing/configuring-policy-based-routes/configuring-policy-based-routes-pbrs-for-ipv4-traffic.html) can be used instead. This would require you to provide one or more subnet IP Addresses unique for each kubernetes cluster either via Environment variable or Configmap, see [PBR Support](https://github.com/netscaler/netscaler-k8s-ingress-controller/tree/master/docs/how-to/pbr.md)

   Use the following command to provide subnet IPAddresses(SNIPs) to configure Policy Based Routes(PBR) on the NetScaler

   ```
   helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,nsSNIPS='[<NS_SNIP1>\, <NS_SNIP2>\, ...]'
   ```

   [NetScaler Node Controller](https://github.com/netscaler/netscaler-k8s-node-controller) by default also adds static routes while creating the VXLAN tunnel. To use [Policy Based Routing(PBR)] ( https://docs.netscaler.com/en-us/citrix-adc/current-release/networking/ip-routing/configuring-policy-based-routes/configuring-policy-based-routes-pbrs-for-ipv4-traffic.html) to avoid static route clash, both NetScaler Node Controller and NetScaler Ingress Controller has to work in conjunction and has to be started with specific arguments. For more details refer [NSNC-PBR-SUPPORT](https://github.com/netscaler/netscaler-k8s-ingress-controller/blob/master/docs/network/pbr.md#configure-pbr-using-the-citrix-node-controller).

   Use the following command to inform NetScaler Ingress Controller that NetScaler Node Controller is configuring Policy Based Routes(PBR) on the NetScaler

   ```
   helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,clusterName=<unique-cluster-identifier>,nsncPbr=<True/False>
   ```

### Netprofile settings for PBR

NSIC creates one netprofile for PBR and binds it to the servicegroups it manages: `<prefix>pbr_netprof` when `nodeWatch=true` and `nsSNIPS` are set, or `cnc-<clusterName>_netprof` when `nsncPbr` is used with `clusterName`. `netprofileParams` has no effect in other modes. This netprofile uses the NetScaler defaults below, with `mbf` always `DISABLED` regardless of the global MBF mode. Use `netprofileParams` to change any of them:

| Key | Default | Values |
| --- | ------- | ------ |
| mbf | DISABLED | ENABLED, DISABLED |
| srcippersistency | DISABLED | ENABLED, DISABLED |
| overridelsn | DISABLED | ENABLED, DISABLED |
| proxyprotocol | DISABLED | ENABLED, DISABLED |
| proxyprotocoltxversion | V1 | V1, V2 |
| proxyprotocolaftertlshandshake | DISABLED | ENABLED, DISABLED |
| badipactionthreshold | 0 | 0-100000 |

   ```
   helm install my-release netscaler/netscaler-ingress-controller --set nsIP=<NSIP>,license.accept=yes,adcCredentialSecret=<Secret-for-NetScaler-credentials>,nodeWatch=true,nsSNIPS='[<NS_SNIP1>]',netprofileParams.proxyprotocol=ENABLED
   ```

   Or set several keys in a values file (any subset of the keys in the table):

   ```
   netprofileParams:
     mbf: ENABLED
     proxyprotocol: ENABLED
     proxyprotocoltxversion: V2
     srcippersistency: ENABLED
     overridelsn: ENABLED
     badipactionthreshold: 100
   ```

   The same value can be set directly in the NSIC ConfigMap: `NS_NETPROFILE_PARAMS: '{"mbf": "ENABLED", "proxyprotocol": "ENABLED"}'`

- The value is applied at runtime through the NSIC ConfigMap (`NS_NETPROFILE_PARAMS`). Keys you remove are reverted to the default. Manual changes on NetScaler are reverted the next time the NSIC ConfigMap changes, NetScaler is reconfigured, or NSIC restarts.
- Keys are NetScaler (NITRO) netprofile attribute names and are case-insensitive.
- `name`, `td`, `srcip` and `proxyprotocoltlvoptions` cannot be set; invalid keys are reported as events and the valid keys are still applied.
- `proxyprotocol` and `proxyprotocolaftertlshandshake` cannot both be `ENABLED`; if both are, neither is applied and an event is reported.
- All NSIC instances that use the same `clusterName` share the `cnc-<clusterName>_netprof` netprofile and must use the same `netprofileParams`.
- Netprofiles that you name yourself (servicegroup annotations, CRDs, Listener or Gateway configuration) are never changed by NSIC. For PBR they must have `srcip` set to the PBR IPset or SNIP.
- **Upgrade note:** if global MBF mode is enabled on NetScaler, the NSIC PBR netprofile now has `mbf` DISABLED. To keep MBF on this netprofile, set `netprofileParams.mbf=ENABLED`.

For configuring static routes manually on NetScaler VPX or MPX to reach the pods inside the cluster follow:
### For Kubernetes:
1. Obtain podCIDR using below options:
   ```
   kubectl get nodes -o yaml | grep podCIDR
   ```
   * podCIDR: 10.244.0.0/24
   * podCIDR: 10.244.1.0/24
   * podCIDR: 10.244.2.0/24

2. Log on to the NetScaler instance.

3. Add Route in Netscaler VPX/MPX
   ```
   add route <podCIDR_network> <podCIDR_netmask> <node_HostIP>
   ```
4. Ensure that Ingress MPX/VPX has a SNIP present in the host-network (i.e. network over which K8S nodes communicate with each other. Usually eth0 IP is from this network).

   Example:
   * Node1 IP = 192.0.2.1
   * podCIDR  = 10.244.1.0/24
   * add route 10.244.1.0 255.255.255.0 192.0.2.1

### For OpenShift:
1. Use the following command to get the information about host names, host IP addresses, and subnets for static route configuration.
   ```
    oc get hostsubnet
   ```

2. Log on to the NetScaler instance.

3. Add the route on the NetScaler instance using the following command.
   ```add route <pod_network> <podCIDR_netmask> <gateway>```

4. Ensure that Ingress MPX/VPX has a SNIP present in the host-network (i.e. network over which OpenShift nodes communicate with each other. Usually eth0 IP is from this network).

    For example, if the output of the `oc get hostsubnet` is as follows:
    * oc get hostsubnet

        NAME            HOST           HOST IP        SUBNET
        os.example.com  os.example.com 192.0.2.1 10.1.1.0/24

    * The required static route is as follows:

           add route 10.1.1.0 255.255.255.0 192.0.2.1

## Namespace list mode (watchNamespaces)

By default NSIC lists and watches objects in every namespace. Set `watchNamespaces` to watch only some namespaces and lower the load on the Kubernetes API server; nodes stay cluster-wide, so NetScaler static routes to the nodes keep working.

```
helm upgrade <release> <chart> --set "watchNamespaces={team-a,team-b}"
```

With `watchNamespaces` set, the chart:
- sets `WATCH_NAMESPACES` in the controller; the release namespace is always watched as well, so you do not need to list it;
- replaces the cluster-wide read of namespaced kinds with a RoleBinding to `<sa>-namespaced` in each listed namespace and in the release namespace, keeps a smaller ClusterRole `<sa>` for nodes, ingress classes, CRDs and the NetScaler CRs, and adds a Role `<sa>-self` for ConfigMaps in the release namespace;
- uses the `Recreate` update strategy, so the old and new controller never drive the same NetScaler together;
- refuses `rbacRole`, a `watchNamespaces` value with only commas or blanks, and a name that is not a valid namespace name (lowercase letters, digits and `-`, at most 63 characters).

Things to know:
- Every listed namespace must exist. Remove a namespace from `watchNamespaces` before you delete it; otherwise NSIC stops watching that namespace, and on its next start it exits and restarts until the list is fixed (it never removes NetScaler config because of this).
- Objects in namespaces that are not listed are not configured. A default certificate in an unlisted namespace is refused; an analytics collector service in an unlisted namespace is not read, and the current NetScaler analytics config is kept.
- After a long Kubernetes API server outage, restart NSIC (`kubectl rollout restart`) so changes made during the outage are applied.
- Up to 50 namespaces besides the release namespace. A namespace label selector and EndpointSlice mode (`USE_ENDPOINTSLICES`) are not supported in list mode and are not refused, so do not combine them.

See [Watch selected namespaces](https://docs.netscaler.com/en-us/netscaler-k8s-ingress-controller/configure/namespace-list-mode.html) for the full behaviour.

## Uninstalling the Chart
To uninstall/delete the ```my-release``` deployment:

   ```
   helm delete my-release
   ```

The command removes all the Kubernetes components associated with the chart and deletes the release.

## Related documentation

- [NetScaler ingress controller Documentation](https://docs.netscaler.com/en-us/citrix-k8s-ingress-controller/)
- [NetScaler ingress controller GitHub](https://github.com/netscaler/netscaler-k8s-ingress-controller)

## Disabling the service status update

By default the NetScaler ingress controller writes the VIP it has programmed on the NetScaler into
`status.loadBalancer.ingress[].ip` of every type `LoadBalancer` service it manages, which is what
populates the `EXTERNAL-IP` column. In some clusters that write is harmful: OVN-Kubernetes installs a
node-local DNAT rule for any address that appears in a service's load balancer status, so pods on the
same cluster go to the backend pods directly instead of through NetScaler.

Setting `updateServiceStatus: False` stops that write. The NetScaler is still programmed exactly as
before; what changes on the Kubernetes side is listed below.

> **Version requirement.** `updateServiceStatus` is understood by NetScaler ingress controller `4.3.x` and later only; an older image parses the argument list leniently, silently ignores the unknown flag and keeps publishing the VIP. If you also run GSLB, move the `netscaler-gslb-controller` release to `imageTag: 4.3.x` or later **at the same time** -- the status-independent VIP resolution described below runs inside that controller, and an older GSLB controller stops generating `GlobalServiceEntry` objects entirely once the service status is empty.

### What changes when it is disabled

| Area | Effect |
| ----- | ----- |
| `kubectl get svc` | The `EXTERNAL-IP` column stays `<pending>`. The VIP is unchanged on the NetScaler. |
| Argo CD | The built-in health check for a `Service` reports `Healthy` only when `status.loadBalancer.ingress` is non-empty, so such services are reported as `Progressing` and a sync can time out. See below. |
| external-dns | Will not source records from the service status. Annotate each affected service with `external-dns.alpha.kubernetes.io/target: <VIP>`; external-dns reads neither `spec.loadBalancerIP` nor `service.citrix.com/frontend-ip`. |
| GSLB | Endpoint auto-generation falls back to `spec.loadBalancerIP`, then the `service.citrix.com/frontend-ip` annotation, then the `service.citrix.com/lb-ip` annotation that the ingress controller records on the service in place of the status write. If none of these is set, the `GlobalServiceEntry` is not generated and must be supplied manually. **The fallback executes in the NetScaler GSLB controller, not here**, so the `netscaler-gslb-controller` release must also run image `4.3.x` or later. An older GSLB controller has no fallback at all: with the service status empty it silently stops generating `GlobalServiceEntry` objects. |
| Ingress resources | Tier-1 Ingress status is unaffected -- it is governed independently by `updateIngressStatus`. In a dual-tier deployment (this chart in front of `netscaler-cpx-with-ingress-controller`) the tier-2 Ingress status is derived from the tier-1-managed CPX service's `status.loadBalancer.ingress`, so it stops being updated unless that service carries `spec.loadBalancerIP` or the `service.citrix.com/frontend-ip` annotation. |
| Anthos | On `environment == anthos` the controller writes `spec.loadBalancerIP` rather than the status, and this setting suppresses that write too. There is no retraction for it, and `clearStaleServiceStatus` does not apply. |
| Cloud providers | Unaffected. On a cloud-managed `LoadBalancer` service the cloud controller manager owns the status field and continues to write it; this setting only suppresses the ingress controller's own write. |

### Argo CD

If the services concerned are managed by Argo CD, register a health override so that a service with an
empty load balancer status is not reported as `Progressing` forever. In the `argocd-cm` ConfigMap:

```yaml
data:
  resource.customizations.health.Service: |
    hs = {}
    if obj.metadata ~= nil and obj.metadata.annotations ~= nil and
       obj.metadata.annotations["netscaler.com/skip-lb-status-health"] == "true" then
      hs.status = "Healthy"
      hs.message = "EXTERNAL-IP not published (updateServiceStatus is disabled)"
      return hs
    end
    if obj.spec ~= nil and obj.spec.type == "LoadBalancer" then
      if obj.status ~= nil and obj.status.loadBalancer ~= nil and
         obj.status.loadBalancer.ingress ~= nil and
         #obj.status.loadBalancer.ingress > 0 then
        hs.status = "Healthy"
        return hs
      end
      hs.status = "Progressing"
      hs.message = "Waiting for the load balancer to report an external address"
      return hs
    end
    hs.status = "Healthy"
    return hs
```

and annotate only the services whose status the ingress controller no longer publishes:

```yaml
metadata:
  annotations:
    netscaler.com/skip-lb-status-health: "true"
```

Registering this key replaces the built-in `Service` health check for **every** service on the Argo CD
instance, which is why the snippet above re-implements the built-in behaviour for services that do not
carry the annotation. A snippet that unconditionally returns `Healthy` would also hide a cloud load
balancer that is genuinely stuck in `<pending>`.

The override runs in a sandboxed Lua interpreter with the standard libraries disabled, so it must stay
within core language constructs; `string.*`, `os.*` and `io.*` are not available.

The key naming for core (group-less) kinds differs between Argo CD versions: some accept the bare
`resource.customizations.health.Service`, others expect the group-qualified
`resource.customizations.health._Service`. Do not guess. Render the override against a real service
manifest first and only disable the setting once it reports `Healthy`:

```
argocd admin settings resource-overrides health ./my-service.yaml --argocd-cm-path ./argocd-cm.yaml
```

Register the override **before** the ingress controller is restarted with `updateServiceStatus: False`,
otherwise the affected applications go to `Progressing` and any sync wave or hook waiting on them
stalls. The alternative, annotating each service with `argocd.argoproj.io/ignore-healthcheck: "true"`,
is evaluated against the live resource, so it only takes effect once the annotation has actually been
applied to the cluster; whether it also releases a blocked sync wave depends on the Argo CD version, so
verify that on a test application before relying on it.

### Migrating an existing cluster

A VIP that was published by an earlier run of the controller stays in the service status after the
setting is turned off, because nothing removes it. To have the controller take it back once, install
with both values set:

```
--set updateServiceStatus=False --set clearStaleServiceStatus=True
```

The controller retracts at most one status entry per service per process, and only when the address
currently in the status is the address it is programming itself and that address was not itself read
out of the status. If a foreign writer -- a cloud controller manager, MetalLB, an operator --
publishes the *same* address that you configured in `spec.loadBalancerIP` or in the
`service.citrix.com/frontend-ip` annotation, the controller cannot tell the two apart and will retract
that entry once. Set `clearStaleServiceStatus` back to `False` afterwards.

Both values are required: `clearStaleServiceStatus` on its own does nothing, because the retraction is
reachable only on the code path taken when publication is off. Setting both also switches the
Deployment to `strategy: Recreate` for the duration, so that a publishing pod and a retracting pod
never overlap and PATCH the service against each other; that means a brief gap with no controller
running during the rollout. Revert `clearStaleServiceStatus` to `False` to get the default rolling
update back.

This section does not apply to `environment: anthos`, where the suppressed write is
`spec.loadBalancerIP` rather than the status, and to which no retraction applies.
