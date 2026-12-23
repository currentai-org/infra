{{/*
Expand the name of the chart.
*/}}
{{- define "otari.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "otari.fullname" -}}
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
{{- define "otari.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels.
*/}}
{{- define "otari.labels" -}}
helm.sh/chart: {{ include "otari.chart" . }}
{{ include "otari.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels.
*/}}
{{- define "otari.selectorLabels" -}}
app.kubernetes.io/name: {{ include "otari.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
ServiceAccount name.
*/}}
{{- define "otari.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "otari.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Resolved container image reference, supporting tag, digest, or tag@digest.
*/}}
{{- define "otari.image" -}}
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
{{- fail "otari: either image.tag or image.digest must be set" -}}
{{- end -}}
{{- end }}

{{/*
PersistentVolumeClaim name.
*/}}
{{- define "otari.pvcName" -}}
{{- if .Values.persistence.existingClaim -}}
{{- .Values.persistence.existingClaim -}}
{{- else -}}
{{- printf "%s-data" (include "otari.fullname" .) -}}
{{- end -}}
{{- end }}

{{/*
Secret holding the two Postgres connection strings.
*/}}
{{- define "otari.databaseSecretName" -}}
{{- printf "%s-database" (include "otari.fullname" .) -}}
{{- end }}

{{/*
Name of the stand-in model's resources.
*/}}
{{- define "otari.standInName" -}}
{{- printf "%s-stand-in-model" (include "otari.fullname" .) -}}
{{- end }}

{{/*
Labels for the helper pods (database set-up, stand-in model). The name differs from
otari.selectorLabels on purpose: Otari's Service and NetworkPolicy must never pick these pods.
Call with (dict "root" $ "component" "<name>").
*/}}
{{- define "otari.helperSelectorLabels" -}}
app.kubernetes.io/name: {{ include "otari.name" .root }}-{{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end }}
