{{- /* The settings of the engine. KAITO applies new ones only when the Workspace
names another ConfigMap: hence the value in the name. */ -}}
{{- define "local-model.configName" -}}
{{ printf "%s-context-%d" .name (int64 .maxModelLen) }}
{{- end -}}
