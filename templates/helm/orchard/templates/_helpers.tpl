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
groves.namespaces, validated, as a JSON list of {name, build}. An unset build namespace
takes the provider's own default. All namespaces in the list must differ.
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
{{- $build := default (printf "%s-build" $name) $entry.buildNamespace -}}
{{- if gt (len $build) 63 -}}
{{- fail (printf "groves.namespaces: build namespace %s is longer than 63 characters: set a shorter buildNamespace" $build) -}}
{{- end -}}
{{- range $namespace := list $name $build -}}
{{- if eq $namespace $.Release.Namespace -}}
{{- fail (printf "groves.namespaces: %s is the release namespace" $namespace) -}}
{{- end -}}
{{- if hasKey $seen $namespace -}}
{{- fail (printf "groves.namespaces: %s is used more than once" $namespace) -}}
{{- end -}}
{{- $_ := set $seen $namespace true -}}
{{- end -}}
{{- $out = append $out (dict "name" $name "build" $build) -}}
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
{{- if not (kindIs "bool" .Values.groves.createNamespaces) -}}
{{- fail "groves.createNamespaces must be true or false" -}}
{{- end -}}
{{- if not (kindIs "slice" (dig "networkPolicy" "blockedCIDRs" "unset" .Values.groves)) -}}
{{- fail "groves.networkPolicy.blockedCIDRs must be a list" -}}
{{- end -}}
{{- end -}}
{{- end -}}
