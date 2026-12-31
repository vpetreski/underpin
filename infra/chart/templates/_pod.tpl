{{- /* What every pod of this chart shares. Call with (dict "root" $ "name" "web"). */ -}}

{{- define "underpin.labels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end }}

{{- define "underpin.pod" -}}
serviceAccountName: {{ .name }}
automountServiceAccountToken: false
enableServiceLinks: false
securityContext:
  runAsNonRoot: true
  runAsUser: {{ .root.Values.runAsUser }}
  runAsGroup: {{ .root.Values.runAsUser }}
  fsGroup: {{ .root.Values.runAsUser }}
  seccompProfile: { type: RuntimeDefault }
volumes:
  - name: tmp
    emptyDir: { sizeLimit: 256Mi }
  {{- if hasKey .root.Values.aws.secrets .name }}
  - name: secrets
    csi:
      driver: secrets-store.csi.k8s.io
      readOnly: true
      volumeAttributes: { secretProviderClass: underpin-{{ .name }} }
  {{- end }}
{{- end }}

{{- define "underpin.container" -}}
{{- $values := index .root.Values .name -}}
{{- $image := index .root.Values.images $values.image -}}
name: {{ .name }}
image: {{ $image.repository }}@{{ $image.digest }}
{{- with $values.command }}
command: {{ toJson . }}
{{- end }}
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities: { drop: [ALL] }
resources: {{- toYaml $values.resources | nindent 2 }}
volumeMounts:
  - { name: tmp, mountPath: /tmp }
  {{- if eq $values.image "monolith" }}
  - { name: tmp, mountPath: /app/monolith/tmp }
  {{- end }}
  {{- if hasKey .root.Values.aws.secrets .name }}
  - { name: secrets, mountPath: /run/secrets/underpin, readOnly: true }
  {{- end }}
env:
  {{- if $values.port }}
  - { name: PORT, value: {{ $values.port | quote }} }
  {{- end }}
  {{- if eq $values.image "monolith" }}
  - { name: RAILS_ENV, value: production }
  - { name: DATABASE_HOST, value: {{ .root.Values.database.host | quote }} }
  - { name: DATABASE_PORT, value: "5432" }
  - { name: PGSSLMODE, value: {{ .root.Values.database.sslMode | quote }} }
  - { name: ALLOWED_HOSTS, value: {{ join "," .root.Values.web.hosts | quote }} }
  - { name: APPETITE_URL, value: {{ .root.Values.appetiteUrl | default "http://appetite" | quote }} }
envFrom:
  - secretRef: { name: underpin-{{ .name }} }
  {{- end }}
{{- end }}
