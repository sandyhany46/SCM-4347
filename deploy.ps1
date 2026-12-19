# Local CI/CD pipeline: test -> load -> deploy. Stops on first failure.
# Usage: .\deploy.ps1
$ErrorActionPreference = "Continue"
Set-Location $PSScriptRoot

$N       = "4347"
$ns      = "scm-$N"
$cluster = "scm-$N"
$net     = "scm-$N-citest"

New-Item -ItemType Directory -Force logs | Out-Null
$sha     = (git rev-parse --short HEAD)
$log     = "logs\pipeline-$sha.log"
Set-Content -Path $log -Value ""
$orderImg = "scm-$N-order-service:$sha"
$invImg   = "scm-$N-inventory-service:$sha"

function Log($m) {
    $s = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m
    Write-Host $s
    Add-Content -Path $log -Value $s
}
function Cleanup {
    docker rm -f ci-order ci-inventory 2>&1 | Out-Null
    docker network rm $net 2>&1 | Out-Null
}
function Fail($stage) {
    Log "PIPELINE FAILED at stage: $stage"
    Cleanup
    exit 1
}
function Run($stage, [scriptblock]$cmd) {
    Log ">> $stage"
    $global:LASTEXITCODE = 0
    & $cmd 2>&1 | ForEach-Object { $s = "$_"; Write-Host $s; Add-Content -Path $log -Value $s }
    if ($LASTEXITCODE -ne 0) { Fail $stage }
}

Log "Pipeline started for commit $sha"

# Stage 0: must run from a clean commit
$dirty = git status --porcelain -- . ':!logs'
if ($dirty) {
    Log "Working tree is not clean:"
    $dirty | ForEach-Object { Log "  $_" }
    Fail "git-clean-check"
}

# Stage 1: build candidate images (tagged with the commit)
Run "build order image $orderImg"     { docker build -f src/OrderService/Dockerfile -t $orderImg . }
Run "build inventory image $invImg"   { docker build -f src/InventoryService/Dockerfile -t $invImg . }

# Stage 2: test the candidate images in throw-away containers
$b64 = kubectl get secret jwt-secret -n $ns -o jsonpath="{.data.JWT_SECRET}"
if (-not $b64) { Fail "read-jwt-secret-from-cluster" }
$env:JWT_SECRET = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))

Cleanup
Run "create test network"  { docker network create $net }
Run "start test inventory" { docker run -d --name ci-inventory --network $net $invImg }
Run "start test order"     { docker run -d --name ci-order --network $net -p 127.0.0.1:5201:5001 -e INVENTORY_GRPC_URL=http://ci-inventory:5002 -e JWT_SECRET $orderImg }

Log ">> wait for test order service"
$ready = $false
for ($i = 0; $i -lt 30; $i++) {
    try {
        $r = Invoke-WebRequest "http://127.0.0.1:5201/soap/availability?wsdl" -UseBasicParsing -TimeoutSec 2
        if ($r.StatusCode -eq 200) { $ready = $true; break }
    } catch {}
    Start-Sleep -Seconds 1
}
if (-not $ready) { docker logs ci-order --tail 20 2>&1 | ForEach-Object { Log "$_" }; Fail "wait-for-service" }

Run "API + security tests" { .\tests\security-tests.ps1 -BaseUrl "http://127.0.0.1:5201" }
Cleanup
Log "All tests passed"

# Stage 3: load into kind and deploy (only reached if tests passed)
Run "load inventory image into kind" { kind load docker-image $invImg --name $cluster }
Run "load order image into kind"     { kind load docker-image $orderImg --name $cluster }
Run "deploy inventory" { kubectl set image deployment/inventory inventory=$invImg -n $ns }
Run "deploy order"     { kubectl set image deployment/order order=$orderImg -n $ns }
Run "wait inventory rollout" { kubectl rollout status deployment/inventory -n $ns --timeout=120s }
Run "wait order rollout"     { kubectl rollout status deployment/order -n $ns --timeout=120s }
Run "final state" { kubectl get pods -n $ns }

Log "PIPELINE SUCCEEDED for commit $sha"
exit 0
