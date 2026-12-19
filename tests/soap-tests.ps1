param([string]$Root = "http://127.0.0.1:5001")
if (-not $env:JWT_SECRET) { $env:JWT_SECRET = [Environment]::GetEnvironmentVariable("JWT_SECRET","User") }
$t = & (Join-Path $PSScriptRoot "make-token.ps1") -Role admin -Subject admin1
$h = @{ Authorization = "Bearer $t" }
$valid = Join-Path $PSScriptRoot "soap-valid.xml"
$invalid = Join-Path $PSScriptRoot "soap-invalid.xml"
$script:fails = 0

function Check($name, $actual, $expected) {
    $ok = "$actual" -eq "$expected"
    if (-not $ok) { $script:fails++ }
    "{0} {1,-58} expected={2} actual={3}" -f $(if ($ok) { "PASS" } else { "FAIL" }), $name, $expected, $actual
}

function Available($file) {
    $r = Invoke-WebRequest -Method Post -Uri "$Root/soap/availability" -ContentType "text/xml; charset=utf-8" -Headers @{ SOAPAction = "`"$action`"" } -InFile $file -UseBasicParsing
    [regex]::Match($r.Content, '<Available>(\d+)</Available>').Groups[1].Value
}

"=== SOAP tests $(Get-Date) ==="
Invoke-RestMethod -Method Post -Uri "$Root/api/reset" -Headers $h | Out-Null
$wsdl = (Invoke-WebRequest "$Root/soap/availability?wsdl" -UseBasicParsing).Content
$action = [regex]::Match($wsdl, 'soapAction="([^"]*GetAvailability[^"]*)"').Groups[1].Value
Check "WSDL served and SOAPAction found" ($action -ne "") $true

Check "SOAP baseline available" (Available $valid) 4367
$o = Invoke-RestMethod -Method Post -Uri "$Root/api/orders" -Headers $h -ContentType "application/json" -Body '{"customerName":"Alice","resourceId":"4347-R1","quantity":10}'
Check "SOAP reflects REST order (4367-10)" (Available $valid) 4357

"--- raw SOAP Fault (curl) ---"
$raw = curl.exe -s -i -X POST "$Root/soap/availability" -H "Content-Type: text/xml; charset=utf-8" -H "SOAPAction: ""$action""" --data-binary "@$invalid"
$raw
Check "invalid resource -> HTTP 500" ([bool]($raw -match "HTTP/1.1 500")) $true
Check "invalid resource -> SOAP Fault" ([bool]($raw -match "<s:Fault>")) $true

Invoke-RestMethod -Method Delete -Uri "$Root/api/orders/$($o.order.id)" -Headers $h | Out-Null
Invoke-RestMethod -Method Post -Uri "$Root/api/reset" -Headers $h | Out-Null
"Failures: $script:fails"
