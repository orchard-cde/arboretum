{{/*
Name of the Secret holding Fence's signing key: fence.signingKey.existingSecret when
set, otherwise "<release>-fence-signing-key", created by the generator hook Job in
signing-key-job.yaml.

Generator contract. The generator image (fence.signingKey.generator.image) is supplied by
the owner; no default is shipped and nothing in Arboretum can verify it until that image
exists. Run with the Job's ServiceAccount token and the env vars SIGNING_KEY_SECRET_NAME
(the Secret name) and POD_NAMESPACE (the namespace), it must:
  1. Exit 0 and change nothing if that Secret already exists.
  2. Otherwise create the Secret in POD_NAMESPACE with key "signing-key.jwk" holding a
     JWK Set ({"keys":[...]}) that includes a private signing key, then exit 0.
Fence loads the file with JWKSet.load, so a bare JWK is wrong; it cannot write onto its
read-only Secret mount, so the Secret must exist before the pod starts. The Role, in the
release namespace, grants create on Secrets (Kubernetes cannot name-scope create) and get
on this one Secret only (resourceNames); nothing else.
*/}}
{{- define "orchard.signingKeySecret" -}}
{{- if .Values.fence.signingKey.existingSecret -}}
{{- .Values.fence.signingKey.existingSecret -}}
{{- else -}}
{{- printf "%s-fence-signing-key" .Release.Name -}}
{{- end -}}
{{- end -}}
