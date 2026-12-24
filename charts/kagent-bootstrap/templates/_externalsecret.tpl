{{/*
One connection string of the PostgreSQL database that kagent and Substrate share.
Context: name, namespace, user, key (in the Secret), remoteKey (in Key Vault), host.
No role in the string: the applications take theirs after they connect. The
passwords are alphanumeric (phase 1), hence no escaping.
*/}}
{{- define "kagent-bootstrap.connectionSecret" -}}
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: {{ .name }}
  namespace: {{ .namespace }}
spec:
  refreshInterval: 1h
  secretStoreRef:
    kind: SecretStore
    name: keyvault
  target:
    name: {{ .name }}
    creationPolicy: Owner
    template:
      engineVersion: v2
      data:
        {{ .key }}: "postgres://{{ .user }}:{{ "{{ .password }}" }}@{{ .host }}:5432/kagent?sslmode=require"
  data:
    - secretKey: password
      remoteRef:
        key: {{ .remoteKey }}
{{- end }}
