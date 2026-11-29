$ErrorActionPreference='Stop'
$dockerPath='C:/Program Files/Docker/Docker/resources/bin/docker.exe'
& $dockerPath start otb-node1 otb-node2 | Out-Null
foreach($nodeName in @('otb-node1','otb-node2')) {
  & $dockerPath exec $nodeName bash -lc 'pgrep -x sshd >/dev/null || /usr/sbin/sshd'
}
& $dockerPath exec -u opentenbase otb-node1 bash -lc 'cd /data/opentenbase/opentenbase_ctl && /data/opentenbase/install/opentenbase_bin_v5.0/bin/opentenbase_ctl start -c opentenbase_config.ini'
& $dockerPath start otb-memory-service | Out-Null
$serviceProcesses=& $dockerPath top otb-memory-service
if(-not ($serviceProcesses -match 'python -u mem_server.py')) {
  & $dockerPath exec -d otb-memory-service sh -c 'python -u mem_server.py >> /app/evidence/server.log 2>&1'
}
Invoke-RestMethod 'http://localhost:8090/v1/ping'
