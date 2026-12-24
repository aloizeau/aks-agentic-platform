{{- define "kagent-bootstrap.image" -}}
{{ .repository }}:{{ .tag }}@{{ .digest }}
{{- end }}

{{- define "kagent-bootstrap.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: [ALL]
{{- end }}
