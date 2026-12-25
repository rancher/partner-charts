{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "netscaler-ingress-controller.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "netscaler-ingress-controller.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "exporter.fullname" -}}
{{- $name := default .Chart.Name "exporter" .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "servicemonitor.fullname" -}}
{{- $name := default .Chart.Name "netscaler-adc-servicemonitor" .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "servicemonitorlabel" -}}
{{- $name := default .Chart.Name "netscaler-adc-svcmon" .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "nsic.nodeWatchLabelSelectorToString" -}}
{{- $m := . -}}
{{- $parts := list -}}
{{- range $k := (keys $m | sortAlpha) -}}
{{- $parts = append $parts (printf "%s=%s" $k (toString (index $m $k))) -}}
{{- end -}}
{{- join "," $parts -}}
{{- end -}}

{{- define "nsicconfigmap.fullname" -}}
{{- $name := default .Chart.Name "nsic-configmap" .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "netscaler-ingress-controller.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create the name of the service account to use
*/}}
{{- define "netscaler-ingress-controller.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
    {{ default (include "netscaler-ingress-controller.fullname" .) .Values.serviceAccount.name }}
{{- else -}}
    {{ default "default" .Values.serviceAccount.name }}
{{- end -}}
{{- end -}}


{{/*
watchNamespaces as a JSON list: a comma string is split, names are trimmed, blanks and repeats dropped.
A name that is not a valid namespace name fails the render.
*/}}
{{- define "netscaler-ingress-controller.watchNamespaces" -}}
{{- $raw := .Values.watchNamespaces | default list -}}
{{- $given := false -}}
{{- if kindIs "string" $raw }}{{ $given = ne (trim $raw) "" }}{{ $raw = splitList "," $raw }}{{ else }}{{ $given = gt (len $raw) 0 }}{{ end -}}
{{- $names := list -}}
{{- range $raw }}{{ $name := trim (toString .) }}{{ if $name }}{{ $names = append $names $name }}{{ end }}{{ end -}}
{{- range $names }}{{ if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" .) }}{{ fail (printf "watchNamespaces: %q is not a valid namespace name (lowercase letters, digits and '-', at most 63 characters)" .) }}{{ end }}{{ end -}}
{{- if and $given (not $names) }}{{ fail "watchNamespaces has no namespace names, only commas or blanks; set names such as team-a,team-b, or remove it" }}{{ end -}}
{{- $names | uniq | toJson -}}
{{- end -}}

{{/*
Refuse settings that NSIC cannot run with namespace list mode.
*/}}
{{- define "netscaler-ingress-controller.watchNamespacesGates" -}}
{{- if .Values.rbacRole }}
{{- fail "watchNamespaces cannot be combined with rbacRole; remove rbacRole, the chart then creates per-namespace RoleBindings" }}
{{- end }}
{{- end -}}

{{/*
Prints "true" unless haResync.enabled is no, false, off or n (any case); the state ConfigMap and its Role follow it.
*/}}
{{- define "netscaler-ingress-controller.haResyncEnabled" -}}
{{- if not (has ((.Values.haResync | default dict).enabled | toString | lower) (list "no" "false" "off" "n")) }}true{{ end -}}
{{- end -}}

{{/*
Per-release name of the HA resync state ConfigMap; the controller gets it in HA_DURABLE_CM_NAME.
*/}}
{{- define "netscaler-ingress-controller.haResyncConfigMapName" -}}
{{- printf "%s-ha-resync-state" (include "netscaler-ingress-controller.fullname" .) -}}
{{- end -}}

{{/*
Quotes a haResync value; YAML numbers print as integers (1000000, not 1e+06).
*/}}
{{- define "netscaler-ingress-controller.haResyncValue" -}}
{{- if kindIs "float64" . }}{{ . | int64 | quote }}{{ else }}{{ . | quote }}{{ end -}}
{{- end -}}

{{/*
Maps a haResync yes/no value to "yes" or "no"; YAML reads an unquoted yes or no as a boolean.
*/}}
{{- define "netscaler-ingress-controller.haResyncYesNo" -}}
{{- $v := . | toString | lower -}}
{{- if has $v (list "yes" "true" "on" "y") }}"yes"{{ else if has $v (list "no" "false" "off" "n") }}"no"{{ else }}{{ . | quote }}{{ end -}}
{{- end -}}
