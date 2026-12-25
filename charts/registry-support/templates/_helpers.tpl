{{- define "registry-support.image" -}}
{{ .repository }}:{{ .tag }}@{{ .digest }}
{{- end }}

{{- define "registry-support.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: [ALL]
{{- end }}
