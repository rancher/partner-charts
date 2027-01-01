{{/* Pull secrets for chart-managed pods; pods the operator creates inherit them from its ServiceAccounts. */}}
{{- define "speedscale-operator.imagePullSecrets" -}}
{{- with .Values.image.pullSecrets -}}
imagePullSecrets:{{ toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "speedscale.operatorDLP" -}}
{{- $values := .Values.dlp | default dict -}}
{{- $enabled := true -}}
{{- $config := "llm-keys" -}}
{{- if index .Release "IsUpgrade" -}}
  {{- $prior := (lookup "v1" "ConfigMap" .Release.Namespace "speedscale-operator").data | default dict -}}
  {{- $enabled = eq (get $prior "WITH_DLP") "true" -}}
  {{- $config = get $prior "SPEEDSCALE_DLP_CONFIG" -}}
  {{- if not (hasKey $prior "SPEEDSCALE_DLP_CONFIG") -}}
    {{- $config = "standard" -}}
  {{- end -}}
{{- end -}}
{{- if hasKey $values "enabled" -}}
  {{- $enabled = get $values "enabled" -}}
{{- end -}}
{{- if hasKey $values "config" -}}
  {{- $config = get $values "config" -}}
{{- end -}}
{{- dict "enabled" $enabled "config" $config | toJson -}}
{{- end -}}
