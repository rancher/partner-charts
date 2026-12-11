{{- define "cn-rwx.imagePullPolicy" -}}
{{- .Values.imagePullPolicy | default "IfNotPresent" -}}
{{- end }}

{{/* Names from imagePullSecrets: CSI-style {name:} objects or bare strings. */}}
{{- define "cn-rwx.imagePullSecretNames" -}}
{{- $n := list -}}
{{- range .Values.imagePullSecrets -}}
{{- if kindIs "string" . -}}
{{- $n = append $n . -}}
{{- else if .name -}}
{{- $n = append $n .name -}}
{{- end -}}
{{- end -}}
{{- $n | uniq | join "," -}}
{{- end }}

{{/*
adopt=true is the kubectl copy the CRD hook applies when it creates the CRD.
The next upgrade renders cn-rwx again. Helm rejects the existing object
("exists and cannot be imported") unless managed-by, release-name, and
release-namespace match this release. adopt=false omits them; Helm stamps
the same fields itself when it applies the object.
*/}}
{{- define "cn-rwx.fileserver" -}}
{{- $ := .root -}}
{{- $fileserverSpec := $.Values.fileserver.spec | default (dict) -}}
{{- if not (kindIs "map" $fileserverSpec) -}}
{{- fail "fileserver.spec must be an object" -}}
{{- end -}}
apiVersion: nutanix.com/v1alpha1
kind: FileServer
metadata:
  name: {{ $.Values.fileserver.name | default "cn-rwx" }}
{{- if .adopt }}
  namespace: {{ $.Release.Namespace }}
  labels:
    app.kubernetes.io/managed-by: Helm
  annotations:
    meta.helm.sh/release-name: {{ $.Release.Name | quote }}
    meta.helm.sh/release-namespace: {{ $.Release.Namespace | quote }}
{{- end }}
spec:
  {{- with $fileserverSpec.instances }}
  instances: {{ . }}
  {{- end }}
  {{- with $fileserverSpec.cpu }}
  cpu: {{ . | quote }}
  {{- end }}
  {{- with $fileserverSpec.memory }}
  memory: {{ . | quote }}
  {{- end }}
  {{- with $fileserverSpec.pvLimit }}
  pvLimit: {{ . }}
  {{- end }}
  {{- with $fileserverSpec.cacheSize }}
  cacheSize: {{ . | quote }}
  {{- end }}
  {{- with $fileserverSpec.overrides }}
  overrides:
{{ toYaml . | nindent 4 }}
  {{- end }}
  {{- with $fileserverSpec.nodeAffinity }}
  nodeAffinity: {{ . | quote }}
  {{- end }}
  {{- if not $fileserverSpec }}
  {}
  {{- end }}
{{- end }}

{{/*
JSON merge patch containing only user-configured FileServer spec fields.
The CRD hook applies this to an already adopted legacy FileServer before the
first subchart-based Helm upgrade records it in release history.
*/}}
{{- define "cn-rwx.fileserver-config-patch" -}}
{{- $ := .root -}}
{{- if $.Values.fileserver.spec -}}
{{- $spec := deepCopy $.Values.fileserver.spec -}}
{{- if hasKey $spec "cpu" -}}
{{- $_ := set $spec "cpu" (toString $spec.cpu) -}}
{{- end -}}
{{- if and (hasKey $spec "overrides") (kindIs "map" $spec.overrides) -}}
{{- range $_, $override := $spec.overrides -}}
{{- if and (kindIs "map" $override) (hasKey $override "cpu") -}}
{{- $_ := set $override "cpu" (toString $override.cpu) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{ dict "spec" $spec | toJson }}
{{- end -}}
{{- end }}