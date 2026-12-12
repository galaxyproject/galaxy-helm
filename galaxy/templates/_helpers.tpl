{{/*
Expand the name of the chart.
*/}}
{{- define "galaxy.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "galaxy.fullname" -}}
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
{{- define "galaxy.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "galaxy.labels" -}}
helm.sh/chart: {{ include "galaxy.chart" . }}
{{ include "galaxy.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "galaxy.selectorLabels" -}}
app.kubernetes.io/name: {{ include "galaxy.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "galaxy.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "galaxy.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Return the postgresql database name to use
*/}}
{{- define "galaxy-postgresql.fullname" -}}
{{- if .Values.postgresql.existingDatabase -}}
{{- printf "%s" .Values.postgresql.existingDatabase -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name .Values.postgresql.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "galaxy-postgresql.servicename" -}}
{{- if .Values.postgresql.existingDatabase -}}
{{- printf "%s" .Values.postgresql.existingDatabase -}}
{{- else -}}
{{- printf "%s-rw" (include "galaxy-postgresql.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/*
Generate the connection string needed to connect to a Postres database
*/}}
{{- define "galaxy-postgresql.connection-string" -}}
{{- printf "postgresql://%s:%s@%s/galaxy%s" .Values.postgresql.galaxyDatabaseUser (include "galaxy.galaxyDbPassword" .) (include "galaxy-postgresql.servicename" .) .Values.postgresql.galaxyConnectionParams -}}
{{- end -}}

{{/*
Return the rabbitmq cluster to use
*/}}
{{- define "galaxy-rabbitmq.fullname" -}}
{{- if .Values.rabbitmq.existingCluster -}}
{{- printf "%s" .Values.rabbitmq.existingCluster -}}
{{- else -}}
{{- printf "%s-%s-server" .Release.Name .Values.rabbitmq.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/*
Add a trailing slash to a given path, if missing
*/}}
{{- define "galaxy.add_trailing_slash" -}}
{{- if hasSuffix "/" . -}}
{{- printf "%s" . -}}
{{- else -}}
{{- printf "%s/" . -}}
{{- end -}}
{{- end -}}

{{/*
In-cluster base URL for Galaxy, reached via the nginx service.

Includes `ingress.path`, because nginx only defines location blocks under that
prefix -- a prefix-less URL gets nginx's own 404 rather than reaching Galaxy.
Emitted without a trailing slash so callers can append "/api/...".
*/}}
{{- define "galaxy.internalUrl" -}}
{{- $prefix := "" -}}
{{- if ne .Values.ingress.path "/" -}}
{{- $prefix = trimSuffix "/" .Values.ingress.path -}}
{{- end -}}
{{- printf "http://%s-nginx.%s.svc.cluster.local:%d%s" (include "galaxy.fullname" .) .Release.Namespace (int .Values.service.port) $prefix -}}
{{- end -}}

{{/*
Return which PVC to use
*/}}
{{- define "galaxy.pvcname" -}}
{{- if .Values.persistence.existingClaim -}}
{{- printf "%s" .Values.persistence.existingClaim -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name .Values.persistence.name -}}
{{- end -}}
{{- end -}}


{{- define "galaxy.operatorUserSecretName" -}}
{{- printf "%s.%s.credentials.postgresql.cnpg.io" .Values.postgresql.galaxyDatabaseUser (include "galaxy-postgresql.fullname" .) -}}
{{- end -}}

{{- define "galaxy.galaxyDbSecretName" -}}
{{- if .Values.postgresql.galaxyExistingSecret -}}
{{- printf "%s" .Values.postgresql.galaxyExistingSecret  -}}
{{- else -}}
{{- printf "%s" (include "galaxy.operatorUserSecretName" .)  -}}
{{- end -}}
{{- end -}}

{{- define "galaxy.galaxyDbSecretKey" -}}
{{- if and .Values.postgresql.galaxyExistingSecret .Values.postgresql.galaxyExistingSecretKeyRef -}}
{{- printf "%s" .Values.postgresql.galaxyExistingSecretKeyRef  -}}
{{- else -}}
{{- printf "password" -}}
{{- end -}}
{{- end -}}

{{/*
Return galaxy database user password.
Lookup the existing secret values if they exist, or generate a random value
*/}}
{{- define "galaxy.galaxyDbPassword" -}}
{{- $galaxy_secret_name := (include "galaxy.galaxyDbSecretName" .) -}}
{{- $galaxy_secret := (lookup "v1" "Secret" .Release.Namespace $galaxy_secret_name) -}}
{{- if $galaxy_secret -}}
    {{- $galaxy_key_ref := (include "galaxy.galaxyDbSecretKey" .) -}}
    {{- index $galaxy_secret "data" $galaxy_key_ref | b64dec -}}
{{- else if .Values.postgresql.galaxyDatabasePassword -}}
    {{- .Values.postgresql.galaxyDatabasePassword -}}
{{- else -}}
    {{- $randomValue := (randAlphaNum 32) -}}
    {{- $generatedValue := (set .Values.postgresql "galaxyDatabasePassword" $randomValue) -}}
    {{- .Values.postgresql.galaxyDatabasePassword -}}
{{- end -}}
{{- end -}}

{{/*
Suffix of the marker files that the setup jobs write when they finish and the Galaxy pods wait for.
It changes on every Helm revision and whenever the image, the configuration or setupJob change, so
pods wait for this rollout's setup jobs instead of finding a marker left by an earlier one. The
content matters under Argo CD, which renders with `helm template`, where .Release.Revision is
always 1. It is part of every Galaxy pod spec, so it must not depend on anything random.
*/}}
{{- define "galaxy.setup-marker-suffix" -}}
{{- $inputs := list .Release.Revision .Chart.Version .Values.image .Values.setupJob
    (include "galaxy.cloudToolbox.source" .)
    (include (print .Template.BasePath "/configs-galaxy.yaml") . | sha256sum)
    (include (print .Template.BasePath "/configmap-galaxy-rules.yaml") . | sha256sum)
    (include (print .Template.BasePath "/configmap-extra-files.yaml") . | sha256sum) -}}
{{- toJson $inputs | sha256sum | trunc 12 -}}
{{- end -}}

{{/*
Creates the bash command for the init container used to place files and change permissions in the galaxy pods
*/}}
{{- define "galaxy.init-container-commands" -}}
echo "[`date`] - Init mounts container starting. Running as user `id`.";
echo "[`date`] - Copying Galaxy configuration files to /galaxy/server/config/mutable/...";
echo "[`date`] - Copying integrated_tool_panel.xml";
cp -anL /galaxy/server/config/integrated_tool_panel.xml /galaxy/server/config/mutable/integrated_tool_panel.xml;
echo "[`date`] - Copying sanitize_allowlist.txt";
cp -anL /galaxy/server/config/sanitize_allowlist.txt /galaxy/server/config/mutable/sanitize_allowlist.txt;
echo "[`date`] - Copying data_manager_conf.xml";
cp -anL /galaxy/server/config/data_manager_conf.xml.sample /galaxy/server/config/mutable/shed_data_manager_conf.xml;
echo "[`date`] - Copying tool_data_table_conf.xml";
cp -anL /galaxy/server/config/shed_tool_data_table_conf.xml /galaxy/server/config/mutable/shed_tool_data_table_conf.xml;
echo "[`date`] - Copying tool-data directory";
cp -aruL /galaxy/server/tool-data {{.Values.persistence.mountPath}}/;
echo "[`date`] - Copying tools directory";
cp -aruL /galaxy/server/tools {{.Values.persistence.mountPath}}/;
echo "[`date`] - Pre-creating Galaxy database directories...";
mkdir -p /galaxy/server/database/cache/compiled_templates;
mkdir -p /galaxy/server/database/tmp;
mkdir -p /galaxy/server/database/object_store_cache;
mkdir -p /galaxy/server/database/jobs_directory;
if [ -d /galaxy/server/database/files ]; then GALAXY_DATASET_DIR=/galaxy/server/database/files; else GALAXY_DATASET_DIR=/galaxy/server/database/objects; fi;
mkdir -p "$GALAXY_DATASET_DIR";
chown -R {{ .Values.securityContext.runAsUser }}:{{ .Values.securityContext.runAsGroup }} /galaxy/server/database/cache /galaxy/server/database/tmp /galaxy/server/database/object_store_cache /galaxy/server/database/jobs_directory "$GALAXY_DATASET_DIR";
echo "[`date`] - Syncing file system...";
sync;
echo "[`date`] - Init mounts container copy commands done.";
echo "[`date`] - Init mounts container done." > /galaxy/server/config/mutable/init_mounts_done_{{ include "galaxy.setup-marker-suffix" . }};
{{- end -}}

{{/*
Creates the bash command for the handlers to wait for init scripts
*/}}
{{- define "galaxy.init-container-wait-command" -}}
{{- $markerSuffix := include "galaxy.setup-marker-suffix" $ -}}
echo "[`date`] Initialization waits starting. Running as user `id`.";
until [ -f /galaxy/server/config/mutable/init_db_done_{{ $markerSuffix }} ]; do echo "[`date`] Waiting for DB initialization..."; sleep 1; done;
{{- if $.Values.rabbitmq.enabled }}
until timeout 1 bash -c "echo > /dev/tcp/{{ template "galaxy-rabbitmq.fullname" $ }}/{{.Values.rabbitmq.port}}"; do echo "[`date`] Waiting for rabbitmq service..."; sleep 1; done;
{{- end }}
until [ -f /galaxy/server/config/mutable/init_mounts_done_{{ $markerSuffix }} ]; do echo "[`date`] Waiting for copying onto NFS (looking for file /galaxy/server/config/mutable/init_mounts_done_{{ $markerSuffix }})..."; sleep 1; done;
until [ -s /galaxy/server/config/mutable/shed_tool_data_table_conf.xml ] && grep -q "<tables>" /galaxy/server/config/mutable/shed_tool_data_table_conf.xml; do echo "[`date`] Waiting for shed_tool_data_table_conf.xml to be synced and readable..."; sleep 1; done;
{{- if eq (include "galaxy.cloudToolbox.source" $) "archive" }}
until [ -f /galaxy/server/config/mutable/init_clone_done_{{ $markerSuffix }} ]; do echo "[`date`] Waiting for refdata copying..."; sleep 1; done;
{{- end }}
echo "[`date`] Initialization waits complete.";
{{- end -}}

{{/*
Creates shell commands for downloading and extracting archives if modified
*/}}
{{- define "galaxy.extract-archive-if-changed-command" -}}
if [ -f {{ .extractPath }}/{{ base .downloadUrl }}_timestamp ]; then
  echo "[`date`] - Running as `id`. File {{ .downloadUrl }} previously downloaded. Only downloading if changed, to {{ .extractPath }}...";
  wget -qO- --header="If-Modified-Since: `cat {{ .extractPath }}/{{ base .downloadUrl }}_timestamp`" {{ .downloadUrl }} | tar -xvz -C / || echo File not changed, ignoring....;
else
  echo "[`date`] - Running as `id`. File not previously downloaded. Downloading and extracting {{ .downloadUrl }} to {{ .extractPath }}...";
  wget -qO- {{ .downloadUrl }} | tar -xvz -C / || exit 1;
fi;
wget --server-response --spider {{ .downloadUrl }} 2>&1 | grep -i "Last-Modified: " | cut -c18- > {{ .extractPath }}/{{ base .downloadUrl }}_timestamp;
echo "[`date`] - Completed download and extraction of {{ .downloadUrl }};"
{{- end -}}


{{/*
Make string DNS-compliant by turning to lowercase then removing all noncompliant characters
*/}}
{{- define "galaxy.makeDnsCompliant" -}}
{{- (printf "%s" (regexReplaceAll "[^a-z0-9-]" (. | lower) "")) | trunc 63 | trimSuffix "-"  }}
{{- end -}}

{{/*
Get unique name for extra files
*/}}
{{- define "galaxy.getExtraFilesUniqueName" -}}
{{- (printf "%s" (include "galaxy.makeDnsCompliant" (printf "extra-%s-%s" (include "galaxy.getFilenameFromPath" .) (. | sha256sum))))  }}
{{- end -}}

{{/*
Extract the filename portion from a file path
*/}}
{{- define "galaxy.getFilenameFromPath" -}}
{{- printf "%s" (. | splitList "/" | last) -}}
{{- end -}}

{{/*
Define pod env vars
*/}}
{{- define "galaxy.podEnvVars" -}}
{{- if .Values.extraEnv }}
{{ tpl (toYaml .Values.extraEnv) . | indent 12 }}
{{- end }}
            - name: GALAXY_DB_USER_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: '{{ include "galaxy.galaxyDbSecretName" . }}'
                  key: '{{ include "galaxy.galaxyDbSecretKey" . }}'
            - name: GALAXY_CONFIG_OVERRIDE_DATABASE_CONNECTION
              value: postgresql://{{ .Values.postgresql.galaxyDatabaseUser }}:$(GALAXY_DB_USER_PASSWORD)@{{ template "galaxy-postgresql.servicename" . }}/galaxy{{- .Values.postgresql.galaxyConnectionParams }}
            - name: GALAXY_CONFIG_OVERRIDE_ID_SECRET
              valueFrom:
                secretKeyRef:
                  name: "{{ .Release.Name }}-galaxy-secrets"
                  key: "galaxy-config-id-secret"
            - name: PYTHONPATH
              value: /galaxy/server/lib
            - name: GALAXY_CONFIG_FILE
              value: /galaxy/server/config/galaxy.yml
{{- if .Values.rabbitmq.enabled }}
            - name: GALAXY_RABBITMQ_USERNAME
              valueFrom:
                secretKeyRef:
                  name: {{ tpl .Values.rabbitmq.existingSecret . }}
                  key: username
            - name: GALAXY_RABBITMQ_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: {{ tpl .Values.rabbitmq.existingSecret . }}
                  key: password
            - name: GALAXY_CONFIG_OVERRIDE_AMQP_INTERNAL_CONNECTION
              value: {{ .Values.rabbitmq.protocol }}://$(GALAXY_RABBITMQ_USERNAME):$(GALAXY_RABBITMQ_PASSWORD)@{{ template "galaxy-rabbitmq.fullname" . }}:{{ .Values.rabbitmq.port }}
{{- end }}
{{- end -}}


{{/*
Define pod priority class
*/}}
{{- define "galaxy.pod-priority-class" -}}
{{- if .Values.jobs.priorityClass.existingClass -}}
{{- tpl .Values.jobs.priorityClass.existingClass . -}}
{{- else -}}
{{- printf "%s-job-priority" (include "galaxy.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/*
Define extra persistent volumes
*/}}
{{- define "galaxy.extra_pvc_mounts" -}}
  {{- if .Values.extraVolumes }}
    {{- range $num, $entry := .Values.extraVolumes }}
      {{- if $entry.name }}
        {{- if $entry.persistentVolumeClaim}}
          {{- if $entry.persistentVolumeClaim.claimName }}
            {{- range $num, $mount := $.Values.extraVolumeMounts }}
              {{- if $mount.name }}
                {{- if (eq $entry.name $mount.name) }}
                  {{- if $mount.mountPath -}}
                    ,{{- tpl $entry.persistentVolumeClaim.claimName $ -}}:{{- tpl $mount.mountPath $ -}}
                  {{- end }}
                {{- end }}
              {{- end }}
            {{- end }}
          {{- end }}
        {{- end }}
      {{- end }}
    {{- end }}
  {{- end -}}
{{- end -}}

{{/*
The legacy repository also supplies builds, lengths and direct .loc files.
Additional repository subpaths share the reference-data PVC.
*/}}
{{- define "galaxy.refdata_volume_mounts" -}}
{{- if .Values.refdata.enabled }}
- name: refdata-gxy
  mountPath: /cvmfs/data.galaxyproject.org
  {{- if eq .Values.refdata.type "cvmfs" }}
  subPath: data.galaxyproject.org
  mountPropagation: HostToContainer
{{- range $repository, $config := .Values.refdata.cvmfsAdditionalRepositories }}
{{- if $config.enabled }}
- name: refdata-gxy
  mountPath: {{ printf "/cvmfs/%s" $repository }}
  subPath: {{ $repository }}
  readOnly: true
  mountPropagation: HostToContainer
{{- end }}
{{- end }}
  {{- end }}
{{- end }}
{{- end -}}

{{/* Comma-prefixed entries for the Kubernetes runner's PVC mount list. */}}
{{- define "galaxy.refdata_pvc_mounts" -}}
{{- if .Values.refdata.enabled -}}
{{- $claim := printf "%s-refdata-gxy-pvc" (include "galaxy.fullname" .) -}}
{{- if eq .Values.refdata.type "cvmfs" -}}
,{{ $claim }}/data.galaxyproject.org:/cvmfs/data.galaxyproject.org:r
{{- range $repository, $config := .Values.refdata.cvmfsAdditionalRepositories -}}
{{- if $config.enabled -}}
,{{ $claim }}/{{ $repository }}:/cvmfs/{{ $repository }}:r
{{- end -}}
{{- end -}}
{{- else -}}
,{{ $claim }}:/cvmfs/data.galaxyproject.org:r
{{- end -}}
{{- end -}}
{{- end -}}

{{/* Comma-prefixed XML paths to append to Galaxy's local table config. */}}
{{- define "galaxy.refdata_table_configs" -}}
{{- if .Values.refdata.enabled -}}
,/cvmfs/data.galaxyproject.org/managed/location/tool_data_table_conf.xml,/cvmfs/data.galaxyproject.org/byhand/location/tool_data_table_conf.xml
{{- if eq .Values.refdata.type "cvmfs" -}}
{{- range $repository, $config := .Values.refdata.cvmfsAdditionalRepositories -}}
{{- if $config.enabled -}}
{{- range $path := $config.toolDataTableConfigPaths -}}
,/cvmfs/{{ $repository }}/{{ $path }}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Worker hosts must mount these paths before they can be bound into containers.
Tool repository binds are configured separately.
*/}}
{{- define "galaxy.refdata_container_volumes" -}}
{{- if .Values.refdata.enabled -}}
/cvmfs/data.galaxyproject.org:/cvmfs/data.galaxyproject.org:ro
{{- if eq .Values.refdata.type "cvmfs" -}}
{{- range $repository, $config := .Values.refdata.cvmfsAdditionalRepositories -}}
{{- if $config.enabled -}}
,/cvmfs/{{ $repository }}:/cvmfs/{{ $repository }}:ro
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Render the `parentRefs:` block for an HTTPRoute, or nothing at all when neither
`gateway.create` nor `gateway.existingGateway` is set (lets a Gateway API v1.4+
default Gateway attach the route).
*/}}
{{- define "galaxy.gateway.parentRefs" -}}
{{- $fullName := include "galaxy.fullname" . -}}
{{- if .Values.gateway.existingGateway }}
parentRefs:
  - name: {{ .Values.gateway.existingGateway }}
    namespace: {{ .Values.gateway.existingGatewayNamespace | default .Release.Namespace }}
{{- else if .Values.gateway.create }}
parentRefs:
  - name: {{ printf "%s-gateway" $fullName }}
    namespace: {{ .Release.Namespace }}
{{- end }}
{{- end -}}


{{/*
How the Cloud toolset (cloud.galaxyproject.org: tool confs, wrappers, scripts
and test data) reaches Galaxy: "archive", "cvmfs" or "none". Every mount,
setup container, wait and config path for it derives from this one value.
*/}}
{{- define "galaxy.cloudToolbox.source" -}}
{{- $source := .Values.cloudToolbox.source -}}
{{- if eq $source "cvmfs" -}}
{{- if not (and .Values.refdata.enabled (eq .Values.refdata.type "cvmfs")) -}}
{{- fail "cloudToolbox.source: cvmfs mounts the repository through the reference-data CSI volume, so it needs refdata.enabled: true and refdata.type: cvmfs. Set cloudToolbox.source to archive to download it instead, or to none to leave it out." -}}
{{- end -}}
{{- with (index .Values.refdata.cvmfsAdditionalRepositories "cloud.galaxyproject.org") -}}
{{- if .enabled -}}
{{- fail "cloudToolbox.source: cvmfs already mounts cloud.galaxyproject.org; remove it from refdata.cvmfsAdditionalRepositories." -}}
{{- end -}}
{{- end -}}
cvmfs
{{- else if eq $source "archive" -}}
{{- if .Values.setupJob.downloadToolConfs.enabled }}archive{{ else }}none{{ end -}}
{{- else if eq $source "none" -}}
none
{{- else -}}
{{- fail (printf "cloudToolbox.source must be cvmfs, archive or none, not %q." $source) -}}
{{- end -}}
{{- end -}}

{{/* Where Galaxy sees the Cloud toolset; empty when there is none. */}}
{{- define "galaxy.cloudToolbox.path" -}}
{{- $source := include "galaxy.cloudToolbox.source" . -}}
{{- if eq $source "cvmfs" -}}
/cvmfs/cloud.galaxyproject.org
{{- else if eq $source "archive" -}}
{{- trimSuffix "/" .Values.setupJob.downloadToolConfs.volume.mountPath -}}
{{- end -}}
{{- end -}}

{{/* Volume mount list entries for the Cloud toolset. */}}
{{- define "galaxy.cloudToolbox.volumeMounts" -}}
{{- $source := include "galaxy.cloudToolbox.source" . -}}
{{- if eq $source "cvmfs" }}
- name: refdata-gxy
  mountPath: {{ include "galaxy.cloudToolbox.path" . }}
  subPath: cloud.galaxyproject.org
  readOnly: true
  mountPropagation: HostToContainer
{{- else if eq $source "archive" }}
- name: galaxy-data
  mountPath: {{ .Values.setupJob.downloadToolConfs.volume.mountPath }}
  subPath: {{ .Values.setupJob.downloadToolConfs.volume.subPath }}
{{- end }}
{{- end -}}

{{/* Comma-prefixed entry for the Kubernetes runner's PVC mount list. */}}
{{- define "galaxy.cloudToolbox.pvcMounts" -}}
{{- $source := include "galaxy.cloudToolbox.source" . -}}
{{- if eq $source "cvmfs" -}}
,{{ include "galaxy.fullname" . }}-refdata-gxy-pvc/cloud.galaxyproject.org:{{ include "galaxy.cloudToolbox.path" . }}:r
{{- else if eq $source "archive" -}}
,{{ include "galaxy.pvcname" . }}/{{ .Values.setupJob.downloadToolConfs.volume.subPath }}:{{ .Values.setupJob.downloadToolConfs.volume.mountPath }}:r
{{- end -}}
{{- end -}}
