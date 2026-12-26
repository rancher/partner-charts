# alchemi-activation (Helm chart)

The activation step as a Helm chart: registry access for the Alchemi release images (a
`kubernetes.io/dockerconfigjson` pull secret in each namespace) and, for customers, the
signed license (`Secret alchemi-license`, key `jwt`). It also keeps the activation file in
`Secret alchemi-activation` (release namespace).

| Mode | Install | What happens |
|---|---|---|
| **file** | `--set-file activation=./alchemi-activation.yaml` | the Secrets are rendered directly; nothing is called |
| **trial** | `--set request.email=you@company.com` | a `pre-install,pre-upgrade` hook Job asks `https://activate.alchemistudio.ai/v1/trial?format=yaml` once for **this cluster** (kube-system namespace UID) and writes the same Secrets through the Kubernetes API |

```bash
helm upgrade --install alchemi-activation ./helm/alchemi-activation \
  -n alchemi-operator-system --create-namespace --wait \
  --set request.email=you@company.com --set request.domain=app.example.com
```

- **Re-install / upgrade** on the same cluster keeps the existing activation (the hook
  finds `Secret alchemi-activation`). After an uninstall that also deleted that Secret, the
  service answers status "exists" with no file — install with the emailed file.
  An "exists" answer never touches a stored Secret.
- **Hook**: public `curlimages/curl` (sh + curl only; mirror it via `hook.image`), non-root,
  read-only root FS, no capabilities. RBAC: get the `kube-system` namespace object only;
  get/create/update Secrets only in the listed namespaces. Hook RBAC + Job are deleted on
  success. The registry token is never printed.
- **Namespaces** (`pullSecret.namespaces`, `licenseSecret.namespace`) are created when
  missing and are never deleted by `helm uninstall`.
- Trial = registry access (token valid to trial end + 3 days) plus the signed 15-day trial
  license (`type: trial`, no `domain`), written to `Secret alchemi-license`. Pulls come from
  `alchemiacr.azurecr.io` with the pull secret; no image copy. The platform chart copies the pull
  secret into every namespace it uses and never sets an expected domain for a trial. A paid
  customer file installs the same way. When the trial ends the apps keep their data; contact
  sales to convert (conversion arrives in the next version).

Tested: `helm lint`, `helm template` (both modes + error cases), and `files/activate.sh`
against a fake Kubernetes API + fake service (first install, re-install, cluster already
has a trial, license present). Not yet run on a real cluster.
