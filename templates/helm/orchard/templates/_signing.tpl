{{/*
Name of the Secret holding Fence's signing key: fence.signingKey.existingSecret when
set, otherwise the chart-generated "<release>-fence-signing-key" (rendered by a later task).
*/}}
{{- define "orchard.signingKeySecret" -}}
{{- if .Values.fence.signingKey.existingSecret -}}
{{- .Values.fence.signingKey.existingSecret -}}
{{- else -}}
{{- printf "%s-fence-signing-key" .Release.Name -}}
{{- end -}}
{{- end -}}
