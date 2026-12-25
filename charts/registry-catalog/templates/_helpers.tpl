{{- /* The MCP server first: a document may only refer to an earlier one. toJson
quotes the texts: a JSON string is a YAML one. */ -}}
{{- define "registry-catalog.documents" -}}
apiVersion: ar.dev/v1alpha1
kind: MCPServer
metadata:
  name: kagent
spec:
  title: "Agents de la plateforme"
  description: "Liste les agents de la plateforme et leur envoie une question. Accessible depuis le cluster, avec un jeton Entra ID."
  remote:
    type: streamable-http
    url: {{ .Values.mcpUrl | toJson }}
{{- range .Values.agents }}
---
apiVersion: ar.dev/v1alpha1
kind: Agent
metadata:
  name: {{ .name }}
spec:
  title: {{ .name | toJson }}
  description: {{ .description | toJson }}
{{- end }}
{{- end }}

{{- define "registry-catalog.image" -}}
{{ .repository }}:{{ .tag }}@{{ .digest }}
{{- end }}
