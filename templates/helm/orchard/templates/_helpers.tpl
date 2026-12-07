{{/* Resource name prefix: <release>-orchard unless the release name already contains the chart name. */}}
{{- define "orchard.fullname" -}}
{{- if contains .Chart.Name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name .Chart.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/* Common labels. */}}
{{- define "orchard.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{- end -}}

{{/* Selector labels; call with (dict "ctx" . "component" "trellis"). */}}
{{- define "orchard.selectorLabels" -}}
app.kubernetes.io/name: {{ .ctx.Chart.Name }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/* In-cluster Service name for a component; call with (dict "ctx" . "component" "trellis"). */}}
{{- define "orchard.svcName" -}}
{{- printf "%s-%s" (include "orchard.fullname" .ctx) .component | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* In-cluster Trellis URL. */}}
{{- define "orchard.trellisUrl" -}}
{{- printf "http://%s:%v" (include "orchard.svcName" (dict "ctx" . "component" "trellis")) .Values.trellis.port -}}
{{- end -}}

{{/* In-cluster Fence URL. */}}
{{- define "orchard.fenceUrl" -}}
{{- printf "http://%s:%v" (include "orchard.svcName" (dict "ctx" . "component" "fence")) .Values.fence.port -}}
{{- end -}}

{{/* Fails the render when a required value is unset. */}}
{{- define "orchard.validate" -}}
{{- range $svc := list "trellis" "canopy" "fence" "gateway" -}}
{{- $v := index $.Values $svc -}}
{{- $_ := required (printf "%s.image.repository is required" $svc) $v.image.repository -}}
{{- $_ := required (printf "%s.image.tag is required" $svc) $v.image.tag -}}
{{- end -}}
{{- $_ := required "trellis.database.url is required" (dig "database" "url" "" .Values.trellis) -}}
{{- $_ := required "ingress.host is required" .Values.ingress.host -}}
{{- $_ := required "trellis.existingSecret is required" .Values.trellis.existingSecret -}}
{{- $_ := required "fence.existingSecret is required" .Values.fence.existingSecret -}}
{{- $_ := required "gateway.existingSecret is required" .Values.gateway.existingSecret -}}
{{- end -}}
