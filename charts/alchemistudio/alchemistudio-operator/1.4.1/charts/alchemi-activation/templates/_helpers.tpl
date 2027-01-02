{{/* The activation file as a map (mode 1). */}}
{{- define "act.file" -}}
{{- if .Values.activation }}{{ .Values.activation | fromYaml | toJson }}{{ else }}{}{{ end -}}
{{- end -}}

{{/* Validate: exactly one mode, and a usable file. */}}
{{- define "act.validate" -}}
{{- $f := include "act.file" . | fromJson -}}
{{- if and .Values.activation .Values.request.email -}}
{{- fail "set either activation (an activation file) or request.email, not both" -}}
{{- end -}}
{{- if and (not .Values.activation) (not .Values.request.email) -}}
{{- fail "nothing to do: set activation (--set-file activation=./alchemi-activation.yaml) or request.email (get a trial)" -}}
{{- end -}}
{{- if .Values.activation -}}
{{- if or (hasKey $f "Error") (not (hasKey $f "registry")) -}}
{{- fail "activation: not an Alchemi activation file (no 'registry' section)" -}}
{{- end -}}
{{- range $k := list "server" "username" "token" -}}
{{- if not (index $f.registry $k) -}}{{- fail (printf "activation: registry.%s is empty" $k) -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "act.labels" -}}
app.kubernetes.io/name: alchemi-activation
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/* Namespaces that need to exist (pull secret targets + license namespace). */}}
{{- define "act.namespaces" -}}
{{- $ns := list .Values.licenseSecret.namespace -}}
{{- range .Values.pullSecret.namespaces }}{{ $ns = append $ns . }}{{ end -}}
{{- without (uniq $ns) .Release.Namespace | toJson -}}
{{- end -}}

{{/* Same check as the parent's op.skipped (see there): global.skipIfInstalled and the ClusterRole
     alchemi-operator-manager owned by a DIFFERENT release -> render nothing. */}}
{{- define "act.skipped" -}}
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
