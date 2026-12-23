{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "nginx-ingress.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "nginx-ingress.fullname" -}}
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
{{- define "nginx-ingress.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Forward only a client certificate nginx verified; drop client-supplied certificate headers.
*/}}
{{- define "nginx-ingress.clientCertSnippet" -}}
set $jans_client_cert "";
if ($ssl_client_verify = SUCCESS) {set $jans_client_cert $ssl_client_escaped_cert;}
proxy_set_header X-ClientCert $jans_client_cert;
proxy_set_header X-Forwarded-Client-Cert "";
proxy_set_header X-Forwarded-Tls-Client-Cert "";
{{- end -}}

{{/*
Annotations from .sources (later ones win) with .snippet put before any user configuration-snippet, so the key appears once.
*/}}
{{- define "nginx-ingress.mergedAnnotations" -}}
{{- $ann := dict -}}
{{- range .sources -}}
{{- if . -}}
{{- $ann = merge (deepCopy .) $ann -}}
{{- end -}}
{{- end -}}
{{- $key := "nginx.ingress.kubernetes.io/configuration-snippet" -}}
{{- if .snippet -}}
{{- $_ := set $ann $key (trim (printf "%s\n%s" .snippet (get $ann $key | default ""))) -}}
{{- end -}}
{{- if $ann -}}
{{ toYaml $ann }}
{{- end -}}
{{- end -}}

{{/*
403 for token/register path variants (trailing slash, ;params) without a verified client certificate. Takes the list of paths.
*/}}
{{- define "nginx-ingress.certPathGuard" -}}
{{- if . -}}
set $jans_cert_required "";
if ($uri ~ "^/jans-auth(;[^/]*)?/restv1(;[^/]*)?/({{ join "|" . }})(/|;|$)") {set $jans_cert_required "1";}
if ($ssl_client_verify != SUCCESS) {set $jans_cert_required "${jans_cert_required}1";}
if ($jans_cert_required = "11") {return 403;}
{{- end -}}
{{- end -}}
