{{/* Common labels */}}
{{- define "shopora.labels" -}}
app.kubernetes.io/part-of: shopora
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/* Image: <registry>/<name>:<tag> */}}
{{- define "shopora.image" -}}
{{- required "image.registry is required (set in values-dev.yaml)" .root.Values.image.registry -}}/{{ .name }}:{{ required "image.tag is required (set/updated by CI)" .root.Values.image.tag -}}
{{- end -}}

{{/* Probe handler: http -> httpGet(path), else tcpSocket(port) */}}
{{- define "shopora.probe" -}}
{{- if eq .type "http" -}}
httpGet:
  path: {{ .path | default "/" }}
  port: {{ .port }}
{{- else -}}
tcpSocket:
  port: {{ .port }}
{{- end -}}
{{- end -}}
