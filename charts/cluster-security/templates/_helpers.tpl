{{- define "cluster-security.name" -}}
{{- .Chart.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "cluster-security.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "cluster-security.labels" -}}
helm.sh/chart: {{ include "cluster-security.chart" . }}
app.kubernetes.io/name: {{ include "cluster-security.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "cluster-security.dnsEgress" -}}
- to:
    - ipBlock:
        cidr: {{ .Values.coreDnsCidr | quote }}
  ports:
    - protocol: UDP
      port: 53
    - protocol: TCP
      port: 53
{{- end -}}

{{- define "cluster-security.kubeApiEgress" -}}
- to:
    - ipBlock:
        cidr: {{ .Values.kubernetesApiCidr | quote }}
    {{- range .Values.privateSubnetCidrs }}
    - ipBlock:
        cidr: {{ . | quote }}
    {{- end }}
  ports:
    - protocol: TCP
      port: 443
{{- end -}}

{{- define "cluster-security.publicHttpsEgress" -}}
- to:
    - ipBlock:
        cidr: 0.0.0.0/0
        except:
          {{- range .Values.publicEgressExcept }}
          - {{ . | quote }}
          {{- end }}
  ports:
    - protocol: TCP
      port: 443
{{- end -}}

{{- define "cluster-security.publicSmtpEgress" -}}
- to:
    - ipBlock:
        cidr: 0.0.0.0/0
        except:
          {{- range .Values.publicEgressExcept }}
          - {{ . | quote }}
          {{- end }}
  ports:
    - protocol: TCP
      port: 587
{{- end -}}
