{{/* Resource name prefix: <release>-orchard unless the release name already contains the chart name. */}}
{{- define "orchard.fullname" -}}
{{- if contains .Chart.Name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name .Chart.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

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

{{/*
"true" when Kubernetes groves are enabled; dig tolerates a null groves map. This grants
privileges, so a non-boolean fails: the string "false" would otherwise enable them.
*/}}
{{- define "orchard.grovesEnabled" -}}
{{- $enabled := dig "enabled" false (default dict .Values.groves) -}}
{{- if not (kindIs "bool" $enabled) -}}
{{- fail (printf "groves.enabled must be true or false, not a %s" (kindOf $enabled)) -}}
{{- end -}}
{{- if $enabled -}}true{{- end -}}
{{- end -}}

{{/*
groves.namespaces, validated, as a JSON list of names. All of them must differ.
*/}}
{{- define "orchard.groveNamespaces" -}}
{{- $entries := dig "namespaces" (list) .Values.groves -}}
{{- if not (kindIs "slice" $entries) -}}
{{- fail "groves.namespaces must be a list" -}}
{{- end -}}
{{- $out := list -}}
{{- $seen := dict -}}
{{- range $entry := $entries -}}
{{- if not (kindIs "map" $entry) -}}
{{- fail "each entry of groves.namespaces must be a map with a name" -}}
{{- end -}}
{{- $name := required "every entry of groves.namespaces needs a name" $entry.name -}}
{{- if not (and (kindIs "string" $name) (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" (toString $name))) -}}
{{- fail (printf "groves.namespaces: %q is not a valid namespace name (1-63 of a-z, 0-9 and -, starting and ending with a letter or digit)" (toString $name)) -}}
{{- end -}}
{{- if eq $name $.Release.Namespace -}}
{{- fail (printf "groves.namespaces: %s is the release namespace" $name) -}}
{{- end -}}
{{- if hasKey $seen $name -}}
{{- fail (printf "groves.namespaces: %s is used more than once" $name) -}}
{{- end -}}
{{- $_ := set $seen $name true -}}
{{- $out = append $out $name -}}
{{- end -}}
{{- toJson $out -}}
{{- end -}}

{{/*
Fails the render when a required value is unset or malformed. Reads use dig so a
null service or ingress map yields the required-value message, not a nil-pointer
error. Keep the required list in sync with `paths` in tests/negative.sh; keys that have a
default in values.yaml are covered by the --set cases there.
*/}}
{{- define "orchard.validate" -}}
{{- range $svc := list "trellis" "canopy" "fence" "gateway" -}}
{{- $_ := required (printf "%s.image.repository is required" $svc) (dig "image" "repository" "" (default dict (index $.Values $svc))) -}}
{{- $_ := required (printf "%s.image.tag is required" $svc) (dig "image" "tag" "" (default dict (index $.Values $svc))) -}}
{{- end -}}
{{- if ne (int .Values.trellis.replicas) 1 -}}
{{- fail "trellis.replicas must be 1 (the knothole volume is ReadWriteOnce)" -}}
{{- end -}}
{{- $url := required "trellis.database.url is required" (dig "database" "url" "" (default dict .Values.trellis)) -}}
{{- if not (hasPrefix "jdbc:postgresql://" $url) -}}
{{- fail (printf "trellis.database.url must start with jdbc:postgresql:// (got scheme %q)" (regexFind "^[^:/]*" $url)) -}}
{{- end -}}
{{- $_ := required "ingress.host is required" (dig "host" "" (default dict .Values.ingress)) -}}
{{- $_ := required "trellis.existingSecret is required" (dig "existingSecret" "" (default dict .Values.trellis)) -}}
{{- $_ := required "fence.existingSecret is required" (dig "existingSecret" "" (default dict .Values.fence)) -}}
{{- $_ := required "gateway.existingSecret is required" (dig "existingSecret" "" (default dict .Values.gateway)) -}}
{{- $_ := required "trellis.knothole.storage is required" (dig "knothole" "storage" "" (default dict .Values.trellis)) -}}
{{- if eq (include "orchard.grovesEnabled" .) "true" -}}
{{- $_ := include "orchard.groveNamespaces" . -}}
{{- range $key := list "createNamespaces" "createAdmissionPolicy" -}}
{{- if not (kindIs "bool" (index $.Values.groves $key)) -}}
{{- fail (printf "groves.%s must be true or false" $key) -}}
{{- end -}}
{{- end -}}
{{- if not (kindIs "slice" (dig "networkPolicy" "blockedCIDRs" "unset" .Values.groves)) -}}
{{- fail "groves.networkPolicy.blockedCIDRs must be a list" -}}
{{- end -}}
{{- /* Shape only: the API server still rejects a malformed IPv6 address. */ -}}
{{- $v4 := "^((25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])/(3[0-2]|[12]?[0-9])$" -}}
{{- $v6 := "^[0-9a-fA-F]*:[0-9a-fA-F:.]*/(12[0-8]|1[01][0-9]|[1-9]?[0-9])$" -}}
{{- range $cidr := .Values.groves.networkPolicy.blockedCIDRs -}}
{{- if not (or (regexMatch $v4 (toString $cidr)) (regexMatch $v6 (toString $cidr))) -}}
{{- fail (printf "groves.networkPolicy.blockedCIDRs: %q is not a CIDR" (toString $cidr)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
