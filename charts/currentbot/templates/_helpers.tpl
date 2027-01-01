{{/*
Expand the name of the chart.
*/}}
{{- define "currentbot.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "currentbot.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "currentbot.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels.
*/}}
{{- define "currentbot.labels" -}}
helm.sh/chart: {{ include "currentbot.chart" . }}
{{ include "currentbot.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels.
*/}}
{{- define "currentbot.selectorLabels" -}}
app.kubernetes.io/name: {{ include "currentbot.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
ServiceAccount name.
*/}}
{{- define "currentbot.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "currentbot.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Resolved container image reference, supporting tag, digest, or tag@digest.
*/}}
{{- define "currentbot.image" -}}
{{- $repo := required "image.repository is required" .Values.image.repository -}}
{{- $tag := .Values.image.tag | default "" -}}
{{- $digest := .Values.image.digest | default "" -}}
{{- if and $tag $digest -}}
{{- printf "%s:%s@%s" $repo $tag $digest -}}
{{- else if $digest -}}
{{- printf "%s@%s" $repo $digest -}}
{{- else if $tag -}}
{{- printf "%s:%s" $repo $tag -}}
{{- else -}}
{{- fail "currentbot: either image.tag or image.digest must be set" -}}
{{- end -}}
{{- end }}

{{/*
PersistentVolumeClaim name.
*/}}
{{- define "currentbot.pvcName" -}}
{{- if .Values.persistence.existingClaim -}}
{{- .Values.persistence.existingClaim -}}
{{- else -}}
{{- printf "%s-data" (include "currentbot.fullname" .) -}}
{{- end -}}
{{- end }}

{{/*
0 keeps the bot off, 1 runs it. More than one would connect to Slack twice, and Slack splits messages between connections.
Running it needs an image digest: a tag can move.
*/}}
{{- define "currentbot.replicas" -}}
{{- $n := int .Values.replicaCount -}}
{{- if not (has $n (list 0 1)) -}}
{{- fail "currentbot: replicaCount must be 0 or 1" -}}
{{- end -}}
{{- if and (eq $n 1) (not (regexMatch "^sha256:[0-9a-f]{64}$" (.Values.image.digest | default ""))) -}}
{{- fail "currentbot: replicaCount 1 needs image.digest (sha256:...)" -}}
{{- end -}}
{{- $n -}}
{{- end -}}
