#!/usr/bin/env bash
# Backup and restore the explicitly disposable firewall, preserving its identity.
set -Eeuo pipefail
[[ -f /etc/litevmm-lab/source-revision ]]
name=qual-firewall
api(){ curl --max-time 180 -fsS -K /root/.litevmm-curl "http://127.0.0.1:5186/api$1" "${@:2}"; }
job(){ local label=$1 live=$2; api /backups/start -X POST -d "name=$name&live=$live&label=$label" | tee "/var/log/$label-job.json"; }
verify_archive(){
  local result=$1 archive path expected actual
  jq -e '.state=="completed" and .result.bytes>0' "$result"
  archive=$(jq -r .result.archive "$result"); path=$(jq -r .result.path "$result")
  [[ $archive == qual-firewall-*.tar.gz && $path == "/var/lib/vmapi/backups/$name/$archive" ]]
  expected=$(sha256sum "$path" | cut -d' ' -f1)
  actual=$(api "/backups/$name/$archive" | sha256sum | cut -d' ' -f1)
  [[ "$expected" == "$actual" ]]
  tar -tzf "$path" >"/var/log/$archive.contents"
  grep -Fxq "$name/vm.conf" "/var/log/$archive.contents"
  grep -Fxq "$name/disks/disk0.qcow2" "/var/log/$archive.contents"
  printf 'ARCHIVE_SHA256_MATCH %s %s\n' "$archive" "$actual"
}
case ${1:-} in
 live) job qual-live true;;
 check-live)
  verify_archive /var/log/qual-live-result.json
  api "/vms/$name" | jq -e '.state=="running"';;
 stop)
  # A non-live backup of a running VM must fail.
  code=$(curl -sS -K /root/.litevmm-curl -o /var/log/qual-cold-rejected.json -w '%{http_code}' http://127.0.0.1:5186/api/backups/create -X POST -d "name=$name&label=must-reject")
  [[ "$code" == 400 ]] && jq -e '.error' /var/log/qual-cold-rejected.json
  api "/vms/$name/shutdown" -X POST -d 'timeout=30' | jq -e '.state=="stopped" and .graceful==true';;
 cold) job qual-cold false;;
 check-cold) verify_archive /var/log/qual-cold-result.json;;
 restore)
  verify_archive /var/log/qual-cold-result.json
  archive=$(jq -r .result.archive /var/log/qual-cold-result.json)
  api "/vms/$name" | jq -S '.config' > /var/log/qual-pre-restore.json
  # Existing identity must be rejected unless replace was explicitly requested.
  code=$(curl -sS -K /root/.litevmm-curl -o /var/log/qual-restore-rejected.json -w '%{http_code}' http://127.0.0.1:5186/api/backups/restore -X POST -d "name=$name&archive=$archive")
  [[ "$code" == 400 ]] && jq -e '.error' /var/log/qual-restore-rejected.json
  api /backups/restore -X POST -d "name=$name&archive=$archive&replace=true" | jq -e '.imported==true and .vm=="qual-firewall"'
  api "/vms/$name" | jq -S '.config' > /var/log/qual-post-restore.json
  cmp /var/log/qual-pre-restore.json /var/log/qual-post-restore.json
  qemu-img check /var/lib/vmapi/disks/qual-firewall/disk0.qcow2
  api "/vms/$name/start" -X POST -d '' | jq -e '.state=="running"'
  echo 'RESTORE_CONFIG_AND_DISK_PASS';;
 *) exit 2;;
esac
