{{- define "op.labels" -}}
app.kubernetes.io/name: alchemi-operator
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end -}}

{{/* skipIfInstalled (global.skipIfInstalled=true): AI Factory blueprints have no ordering and every blueprint
     install creates this component again. When the cluster-scoped ClusterRole alchemi-operator-manager is
     owned by a DIFFERENT Helm release (another release name or namespace), this release renders NOTHING
     (no operator objects, no activation subchart objects) and skips the install guards. It is read from
     `global` because a subchart (alchemi-activation) cannot see the parent's top-level values and Helm
     cannot compute a dependency `condition`: the subchart repeats this same check (act.skipped).
     lookup is empty under helm template (never skipped); global._simulateForeignOwner="<release>/<ns>" is a
     TEST-ONLY stand-in for the ClusterRole annotations. */}}
{{- define "op.skipped" -}}
{{- if .Values.global.skipIfInstalled -}}
{{- $own := "" -}}
{{- if .Values.global._simulateForeignOwner -}}{{- $own = .Values.global._simulateForeignOwner -}}
{{- else -}}
{{- $cr := lookup "rbac.authorization.k8s.io/v1" "ClusterRole" "" "alchemi-operator-manager" -}}
{{- if $cr -}}
{{- $ann := default dict $cr.metadata.annotations -}}
{{- $own = printf "%s/%s" (index $ann "meta.helm.sh/release-name" | default "") (index $ann "meta.helm.sh/release-namespace" | default "") -}}
{{- end -}}
{{- end -}}
{{- if and $own (ne $own (printf "%s/%s" .Release.Name .Release.Namespace)) -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{/* Install guards: one operator per cluster, fixed namespace, one activation mode. */}}
{{- define "op.guards" -}}
{{- $ns := .Release.Namespace -}}
{{- if ne $ns "alchemistudio-operator" -}}
{{- if or (ne (join "," .Values.activation.pullSecret.namespaces) $ns) (ne .Values.activation.licenseSecret.namespace $ns) -}}
{{- fail (printf "release namespace is %q: either install into namespace alchemistudio-operator, or set activation.pullSecret.namespaces=[%s] and activation.licenseSecret.namespace=%s" $ns $ns $ns) -}}
{{- end -}}
{{- else -}}
{{- if or (ne (join "," .Values.activation.pullSecret.namespaces) $ns) (ne .Values.activation.licenseSecret.namespace $ns) -}}
{{- fail "activation.pullSecret.namespaces must be [alchemistudio-operator] and activation.licenseSecret.namespace alchemistudio-operator (the operator namespace)" -}}
{{- end -}}
{{- end -}}
{{- if and (not .Values.activation.activation) (not .Values.activation.request.email) -}}
{{- fail "activation is required: give an activation file (--set-file activation.activation=./alchemi-activation.yaml) or a trial email (--set activation.request.email=you@company.com)" -}}
{{- end -}}
{{- if and .Values.activation.activation .Values.activation.request.email -}}
{{- fail "give either activation.activation (file) or activation.request.email (trial), not both" -}}
{{- end -}}
{{- if ne .Values.pullSecretName .Values.activation.pullSecret.name -}}
{{- fail "pullSecretName must equal activation.pullSecret.name" -}}
{{- end -}}
{{- /* Another release already owns the cluster-scoped operator objects. lookup is empty under helm template. */ -}}
{{- $cr := lookup "rbac.authorization.k8s.io/v1" "ClusterRole" "" "alchemi-operator-manager" -}}
{{- if $cr -}}
{{- $ann := default dict $cr.metadata.annotations -}}
{{- $owner := index $ann "meta.helm.sh/release-name" | default "" -}}
{{- $ownerNs := index $ann "meta.helm.sh/release-namespace" | default "" -}}
{{- if or (ne $owner .Release.Name) (ne $ownerNs .Release.Namespace) -}}
{{- fail (printf "ClusterRole alchemi-operator-manager already exists and belongs to %s (release %q in namespace %q). Only one AlchemiStudio operator can be installed per cluster; uninstall or reuse that one." (ternary "another owner" "another Helm release" (eq $owner "")) $owner $ownerNs) -}}
{{- end -}}
{{- end -}}
{{- end -}}
