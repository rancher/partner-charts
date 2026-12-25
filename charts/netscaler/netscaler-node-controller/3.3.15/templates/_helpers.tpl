{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "netscaler-k8s-node-controller.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "netscaler-k8s-node-controller.fullname" -}}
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


{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "netscaler-k8s-node-controller.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}


{{/*
Common labels
*/}}
{{- define "netscaler-k8s-node-controller.labels" -}}
helm.sh/chart: {{ include "netscaler-k8s-node-controller.chart" . }}
{{ include "netscaler-k8s-node-controller.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}


{{/*
Add Helm metadata to selector labels specifically for deployments/daemonsets/statefulsets.
*/}}
{{- define "netscaler-k8s-node-controller.selectorLabels" -}}
{{- if .Values.templating -}}
app.kubernetes.io/name: {{ include "netscaler-k8s-node-controller.name" . }}
{{- else -}}
app.kubernetes.io/name: {{ include "netscaler-k8s-node-controller.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}
{{- end -}}

{{/*
Create the name of the service account to use
*/}}
{{- define "netscaler-k8s-node-controller.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
    {{ default (include "netscaler-k8s-node-controller.fullname" .) .Values.serviceAccount.name }}
{{- else -}}
    {{ default "default" .Values.serviceAccount.name }}
{{- end -}}
{{- end -}}


{{/*
Create the name of the RBAC/ServiceAccount/ConfigMap/Prefix for router pods
*/}}
{{- define "netscaler-k8s-node-controller.nsncRouterName" -}}
{{- if .Values.nsncRouterName -}}
    {{ .Values.nsncRouterName | trunc 63 }}
{{- else -}}
    {{- printf "%s-%s" .Release.Name "kube-nsnc-router" | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/*
Create the name of the ConfigMap that helm deploys and NSNC listens to add/delete configurations 
*/}}
{{- define "netscaler-k8s-node-controller.nsncConfigMap" -}}
{{- if .Values.nsncConfigMap.name -}}
    {{ .Values.nsncConfigMap.name | trunc 63 }}
{{- else -}}
    {{ include "netscaler-k8s-node-controller.fullname" . }}
{{- end -}}
{{- end -}}

{{/*
Controller image generation from the final image reference: "new" (3.3.0 or later), "old" (older) or "unknown" (no SemVer tag).
*/}}
{{- define "netscaler-k8s-node-controller.imageGeneration" -}}
{{- $ref := regexReplaceAll "@.*$" (tpl .Values.image . | trim) "" -}}
{{- $last := regexReplaceAll "^.*/" $ref "" -}}
{{- $tag := "" -}}
{{- if contains ":" $last -}}
{{- $tag = regexReplaceAll "^[^:]*:" $last "" -}}
{{- end -}}
{{- if regexMatch "^v?[0-9]+\\.[0-9]+(\\.[0-9]+)?(-(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*)?(\\+[0-9A-Za-z-]+(\\.[0-9A-Za-z-]+)*)?$" $tag -}}
{{- if semverCompare ">=3.3.0-0" $tag -}}new{{- else -}}old{{- end -}}
{{- else -}}
unknown
{{- end -}}
{{- end -}}

{{/*
"true" when the pre-delete uninstall hook is rendered: enabled (also when the key is missing) and the image is not older than 3.3.
*/}}
{{- define "netscaler-k8s-node-controller.uninstallHookEnabled" -}}
{{- $hook := .Values.uninstallHook | default dict -}}
{{- $on := "true" -}}
{{- if and (hasKey $hook "enabled") (not (kindIs "invalid" (index $hook "enabled"))) -}}
{{- $on = toString (index $hook "enabled") -}}
{{- end -}}
{{- if not (has $on (list "true" "false")) -}}
{{- fail (printf "uninstallHook.enabled must be true or false, not %s." $on) -}}
{{- end -}}
{{- if and (eq $on "true") (ne (include "netscaler-k8s-node-controller.imageGeneration" .) "old") -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{/*
"true" or "false" for a switch (args: name, value, default when unset); fails on anything else, such as the string "yes".
*/}}
{{- define "netscaler-k8s-node-controller.flag" -}}
{{- $v := index . 1 -}}
{{- $s := ternary (index . 2) (toString $v) (kindIs "invalid" $v) -}}
{{- if not (has $s (list "true" "false")) -}}
{{- fail (printf "%s must be true or false, not %s." (index . 0) $s) -}}
{{- end -}}
{{- $s -}}
{{- end -}}

{{/*
Uninstall hook Job name. Controllers older than 3.3 delete pods whose name starts with the router name, so it never does.
*/}}
{{- define "netscaler-k8s-node-controller.uninstallHookName" -}}
{{- $router := include "netscaler-k8s-node-controller.nsncRouterName" . | trim -}}
{{- $base := include "netscaler-k8s-node-controller.fullname" . | trunc 52 | trimSuffix "-" -}}
{{- $name := printf "%s-uninstall" $base -}}
{{- if hasPrefix $router $name -}}
{{- $name = printf "%s-%s" (ternary "cleanup" "uninstall" (hasPrefix "u" $router)) $base -}}
{{- end -}}
{{- $name -}}
{{- end -}}

{{/*
Labels of the uninstall hook Job and pod; they never match the Deployment selector.
*/}}
{{- define "netscaler-k8s-node-controller.uninstallHookLabels" -}}
app.kubernetes.io/name: {{ include "netscaler-k8s-node-controller.name" . | trunc 53 | trimSuffix "-" }}-uninstall
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: uninstall-hook
{{- end -}}

{{/*
A value as env text: a whole float64 (a number from a values file) with all its digits, 5000000 and not 5e+06;
anything else as toString. Pass the value as the context.
*/}}
{{- define "netscaler-k8s-node-controller.envText" -}}
{{- if kindIs "float64" . -}}
{{- if eq (floor .) . -}}
{{- printf "%.0f" . -}}
{{- else -}}
{{- toString . -}}
{{- end -}}
{{- else -}}
{{- toString . -}}
{{- end -}}
{{- end -}}
