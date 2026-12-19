param([string]$Root = "http://127.0.0.1:5001", [string]$InventoryContainer = "inventory")
if (-not $env:JWT_SECRET) { $env:JWT_SECRET = [Environment]::GetEnvironmentVariable("JWT_SECRET","User") }
$t = & (Join-Path $PSScriptRoot "make-token.ps1") -Role admin -Subject admin1
$h = @{ Authorization = "Bearer $t" }
$body = '{"customerName":"Alice","resourceId":"4347-R1","quantity":10}'
$script:fails = 0

function Code($method, $uri, $b) {
    $p = @{ Method = $method; Uri = $uri; Headers = $h; UseBasicParsing = $true }
    if ($b) { $p.ContentType = "application/json"; $p.Body = $b }
    try { [int](Invoke-WebRequest @p).StatusCode } catch { [int]$_.Exception.Response.StatusCode }
}

function Check($name, $actual, $expected) {
    $ok = "$actual" -eq "$expected"
    if (-not $ok) { $script:fails++ }
    "{0} {1,-58} expected={2} actual={3}" -f $(if ($ok) { "PASS" } else { "FAIL" }), $name, $expected, $actual
}

"=== gRPC failure test $(Get-Date) ==="
Invoke-RestMethod -Method Post -Uri "$Root/api/reset" -Headers $h | Out-Null
$a = Invoke-RestMethod -Method Post -Uri "$Root/api/orders" -Headers $h -ContentType "application/json" -Body $body
$countBefore = @(Invoke-RestMethod -Uri "$Root/api/orders" -Headers $h).Count
"Baseline: order $($a.order.id) created, orders in store = $countBefore"

"--- stopping $InventoryContainer ---"
docker stop $InventoryContainer | Out-Null
Start-Sleep 2

Check "POST while inventory down -> 503 (not 201)" (Code POST "$Root/api/orders" $body) 503
$countAfter = @(Invoke-RestMethod -Uri "$Root/api/orders" -Headers $h).Count
Check "no new order stored after failed POST" $countAfter $countBefore
Check "DELETE while inventory down -> 503" (Code DELETE "$Root/api/orders/$($a.order.id)" $null) 503
Check "order still Active after failed DELETE" (Invoke-RestMethod -Uri "$Root/api/orders/$($a.order.id)" -Headers $h).status "Active"

"--- starting $InventoryContainer ---"
docker start $InventoryContainer | Out-Null
Start-Sleep 10

Check "service recovered: admin reset -> 200" (Code POST "$Root/api/reset" $null) 200
Check "service recovered: POST -> 201" (Code POST "$Root/api/orders" $body) 201
Invoke-RestMethod -Method Post -Uri "$Root/api/reset" -Headers $h | Out-Null
"Failures: $script:fails"
