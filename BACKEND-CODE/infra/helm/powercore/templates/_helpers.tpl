{{- define "powercore.fullname" -}}
{{ .Release.Name }}
{{- end -}}

{{- define "powercore.labels" -}}
app.kubernetes.io/part-of: powercore
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}
