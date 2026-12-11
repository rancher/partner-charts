{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "gateway-api.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "gateway-api.fullname" -}}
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
{{- define "gateway-api.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
403 for token/register path variants (trailing slash, ;params) without a verified client certificate. Takes the list of paths.
*/}}
{{- define "gateway-api.certPathGuard" -}}
{{- if . -}}
set $jans_cert_required "";
if ($uri ~ "^/jans-auth(;[^/]*)?/restv1(;[^/]*)?/({{ join "|" . }})(/|;|$)") {set $jans_cert_required "1";}
if ($ssl_client_verify != SUCCESS) {set $jans_cert_required "${jans_cert_required}1";}
if ($jans_cert_required = "11") {return 403;}
{{- end -}}
{{- end -}}
