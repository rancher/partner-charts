{{- /* GENERATED FILE DO NOT EDIT */ -}}
{{- /* Transpiled by gotohelm from "github.com/redpanda-data/redpanda-operator/charts/redpanda/v25/telemetry.go" */ -}}

{{- define "_redpanda.MetricsFromFile" -}}
{{- $tag := (index .a 0) -}}
{{- range $_ := (list 1) -}}
{{- $_is_returning := false -}}
{{- $_43_ok_err := (list (semverCompare ">=26.3.2-0" $tag) nil) -}}
{{- $ok := (index $_43_ok_err 0) -}}
{{- $err := (index $_43_ok_err 1) -}}
{{- $_is_returning = true -}}
{{- (dict "r" (and (eq (toJson $err) "null") $ok)) | toJson -}}
{{- break -}}
{{- end -}}
{{- end -}}

{{- define "_redpanda.MetricsConfigMapName" -}}
{{- $poolFullname := (index .a 0) -}}
{{- range $_ := (list 1) -}}
{{- $_is_returning := false -}}
{{- $_is_returning = true -}}
{{- (dict "r" (printf "%.51s-k8s-metrics" $poolFullname)) | toJson -}}
{{- break -}}
{{- end -}}
{{- end -}}

{{- define "_redpanda.MetricsConfigMapData" -}}
{{- $values := (index .a 0) -}}
{{- range $_ := (list 1) -}}
{{- $_is_returning := false -}}
{{- $env := "" -}}
{{- range $_, $value := $values -}}
{{- $env = (printf "%s%s=%s\n" $env $value.name $value.value) -}}
{{- end -}}
{{- if $_is_returning -}}
{{- break -}}
{{- end -}}
{{- $_is_returning = true -}}
{{- (dict "r" (dict "k8s-metrics.env" $env)) | toJson -}}
{{- break -}}
{{- end -}}
{{- end -}}

{{- define "_redpanda.MetricsVolume" -}}
{{- $poolFullname := (index .a 0) -}}
{{- range $_ := (list 1) -}}
{{- $_is_returning := false -}}
{{- $_is_returning = true -}}
{{- (dict "r" (mustMergeOverwrite (dict "name" "") (mustMergeOverwrite (dict) (dict "configMap" (mustMergeOverwrite (dict) (mustMergeOverwrite (dict) (dict "name" (get (fromJson (include "_redpanda.MetricsConfigMapName" (dict "a" (list $poolFullname)))) "r"))) (dict "optional" true)))) (dict "name" "k8s-metrics"))) | toJson -}}
{{- break -}}
{{- end -}}
{{- end -}}

{{- define "_redpanda.MetricsVolumeMount" -}}
{{- range $_ := (list 1) -}}
{{- $_is_returning := false -}}
{{- $_is_returning = true -}}
{{- (dict "r" (mustMergeOverwrite (dict "name" "" "mountPath" "") (dict "name" "k8s-metrics" "mountPath" "/etc/redpanda-k8s-metrics" "readOnly" true))) | toJson -}}
{{- break -}}
{{- end -}}
{{- end -}}

{{- define "_redpanda.MetricsFileEnv" -}}
{{- range $_ := (list 1) -}}
{{- $_is_returning := false -}}
{{- $_is_returning = true -}}
{{- (dict "r" (list (mustMergeOverwrite (dict "name" "") (dict "name" "REDPANDA_METRICS_K8S_FILE" "value" "/etc/redpanda-k8s-metrics/k8s-metrics.env")))) | toJson -}}
{{- break -}}
{{- end -}}
{{- end -}}

