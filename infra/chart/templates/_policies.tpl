{{- define "underpin.hook" -}}
helm.sh/hook: pre-install,pre-upgrade
helm.sh/hook-weight: {{ . | quote }}
helm.sh/hook-delete-policy: before-hook-creation,hook-succeeded
{{- end }}

{{- define "underpin.egress.dns" -}}
- to:
    - namespaceSelector:
        matchLabels: { kubernetes.io/metadata.name: kube-system }
      podSelector:
        matchLabels: { k8s-app: kube-dns }
  ports: [{ protocol: UDP, port: 53 }, { protocol: TCP, port: 53 }]
{{- end }}

{{- define "underpin.egress.database" -}}
{{- with .Values.database.peers }}
- to: {{- toYaml . | nindent 4 }}
  ports: [{ protocol: TCP, port: 5432 }]
{{- end }}
{{- end }}
