param([string]$BaseUrl = "http://127.0.0.1:5001")
if (-not $env:JWT_SECRET) { $env:JWT_SECRET = [Environment]::GetEnvironmentVariable("JWT_SECRET","User") }
$base  = "$BaseUrl/api"
$mk    = Join-Path $PSScriptRoot "make-token.ps1"
$admin = & $mk -Role admin -Subject admin1
$user  = & $mk -Role user  -Subject user1

function Call($method, $uri, $token, $body) {
    $h = @{}
    if ($token) { $h["Authorization"] = "Bearer $token" }
    $p = @{ Method = $method; Uri = $uri; Headers = $h; UseBasicParsing = $true }
    if ($body) { $p.ContentType = "application/json"; $p.Body = $body }
    try {
        $r = Invoke-WebRequest @p
        return @{ Code = [int]$r.StatusCode; Content = $r.Content }
    } catch {
        return @{ Code = [int]$_.Exception.Response.StatusCode; Content = "" }
    }
}
function B($c, $r, $q) { @{ customerName = $c; resourceId = $r; quantity = $q } | ConvertTo-Json -Compress }
$script:fail = 0
function Check($name, $actual, $expect) {
    $ok = ($actual -eq $expect)
    if (-not $ok) { $script:fail++ }
    "{0,-4} {1,-58} expected={2} actual={3}" -f ($(if ($ok) { "PASS" } else { "FAIL" })), $name, $expect, $actual
}
# Reads the remaining capacity of a resource without changing state:
# creates a 1-unit order, reads remainingCapacity, then cancels it.
function Remaining($rid) {
    $r = Call POST "$base/orders" $user (B "probe" $rid 1)
    if ($r.Code -ne 201) { return -1 }
    $j = $r.Content | ConvertFrom-Json
    Call DELETE "$base/orders/$($j.order.id)" $admin $null | Out-Null
    return ([int]$j.remainingCapacity + 1)
}
$R1 = "4347-R1"; $R2 = "4347-R2"

"=== REST CRUD, business rule and capacity tests ==="
Check "admin reset" (Call POST "$base/reset" $admin $null).Code 200
Check "baseline capacity R1" (Remaining $R1) 4367
Check "baseline capacity R2" (Remaining $R2) 4372

$c = Call POST "$base/orders" $user (B "Alice" $R1 10)
Check "POST valid order" $c.Code 201
$j = $c.Content | ConvertFrom-Json
$id = $j.order.id
Check "POST remainingCapacity" $j.remainingCapacity 4357
$g = Call GET "$base/orders/$id" $user $null
Check "GET by id" $g.Code 200
Check "GET returns the same customer" (($g.Content | ConvertFrom-Json).customerName) "Alice"
Check "GET unknown id -> 404" (Call GET "$base/orders/$([guid]::NewGuid())" $user $null).Code 404

Check "POST empty customer -> 400" (Call POST "$base/orders" $user (B "" $R1 5)).Code 400
Check "POST quantity 0 -> 400" (Call POST "$base/orders" $user (B "Bob" $R1 0)).Code 400
Check "POST quantity -5 -> 400" (Call POST "$base/orders" $user (B "Bob" $R1 -5)).Code 400
Check "POST unknown resource -> 404" (Call POST "$base/orders" $user (B "Bob" "4347-R9" 1)).Code 404
Check "state unchanged after rejected POSTs (R1)" (Remaining $R1) 4357

Check "PUT admin quantity 20" (Call PUT "$base/orders/$id" $admin '{"customerName":"Alice","quantity":20}').Code 200
Check "capacity after PUT (4367-20)" (Remaining $R1) 4347
Check "PUT unknown id -> 404" (Call PUT "$base/orders/$([guid]::NewGuid())" $admin '{"customerName":"X","quantity":1}').Code 404
Check "PUT quantity 0 -> 400" (Call PUT "$base/orders/$id" $admin '{"customerName":"Alice","quantity":0}').Code 400
Check "PUT quantity above total capacity -> 409" (Call PUT "$base/orders/$id" $admin '{"customerName":"Alice","quantity":4368}').Code 409
Check "PUT quantity 99999 (over max 10000) -> 400" (Call PUT "$base/orders/$id" $admin '{"customerName":"Alice","quantity":99999}').Code 400
Check "state unchanged after rejected PUTs" (Remaining $R1) 4347

Check "DELETE admin" (Call DELETE "$base/orders/$id" $admin $null).Code 204
Check "capacity restored after DELETE" (Remaining $R1) 4367
Check "DELETE twice -> 409 (no double release)" (Call DELETE "$base/orders/$id" $admin $null).Code 409
Check "PUT on cancelled order -> 409" (Call PUT "$base/orders/$id" $admin '{"customerName":"Alice","quantity":1}').Code 409
Check "state unchanged after double DELETE" (Remaining $R1) 4367

"--- business rule: R1 must retain at least 2 units ---"
Check "R1 quantity 4366 (would leave 1) -> 409" (Call POST "$base/orders" $user (B "Edge" $R1 4366)).Code 409
Check "state unchanged after rule violation" (Remaining $R1) 4367
$e = Call POST "$base/orders" $user (B "Edge" $R1 4365)
Check "R1 quantity 4365 (leaves exactly 2) -> 201" $e.Code 201
$eid = ($e.Content | ConvertFrom-Json).order.id
Check "remainingCapacity is 2" (($e.Content | ConvertFrom-Json).remainingCapacity) 2
Check "one more unit -> 409" (Call POST "$base/orders" $user (B "Edge" $R1 1)).Code 409
Check "cleanup boundary order" (Call DELETE "$base/orders/$eid" $admin $null).Code 204
Check "R1 capacity back to initial" (Remaining $R1) 4367

"--- insufficient capacity (R2 has no retention rule) ---"
Check "R2 quantity 4373 -> 409" (Call POST "$base/orders" $user (B "Big" $R2 4373)).Code 409
Check "state unchanged after insufficient capacity" (Remaining $R2) 4372
$f = Call POST "$base/orders" $user (B "Big" $R2 4372)
Check "R2 quantity 4372 (all units) -> 201" $f.Code 201
$fid = ($f.Content | ConvertFrom-Json).order.id
Check "R2 now empty -> 409" (Call POST "$base/orders" $user (B "Big" $R2 1)).Code 409
Check "cleanup R2 order" (Call DELETE "$base/orders/$fid" $admin $null).Code 204
Check "R2 capacity back to initial" (Remaining $R2) 4372

Check "admin reset (cleanup)" (Call POST "$base/reset" $admin $null).Code 200
"Failures: $script:fail"
if ($script:fail -gt 0) { exit 1 }
