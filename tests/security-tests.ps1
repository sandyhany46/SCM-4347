param([string]$BaseUrl = "http://127.0.0.1:5001")
if (-not $env:JWT_SECRET) { $env:JWT_SECRET = [Environment]::GetEnvironmentVariable("JWT_SECRET","User") }
$base = "$BaseUrl/api"
$mk = Join-Path $PSScriptRoot "make-token.ps1"

$admin   = & $mk -Role admin -Subject admin1
$user    = & $mk -Role user  -Subject user1
$expired = & $mk -Role admin -ExpiresInMinutes -10
$badAud  = & $mk -Role admin -Audience "wrong-audience"
$badIss  = & $mk -Role admin -Issuer "wrong-issuer"
$badSig  = & $mk -Role admin -Secret ("x" * 40)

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

$script:fail = 0
function Check($name, $res, $expect) {
    $ok = ($res.Code -eq $expect)
    if (-not $ok) { $script:fail++ }
    "{0,-4} {1,-45} expected={2} actual={3}" -f ($(if ($ok) { "PASS" } else { "FAIL" })), $name, $expect, $res.Code
}

$order = '{"customerName":"Sec Test","resourceId":"4347-R1","quantity":5}'

Check "admin reset"                    (Call POST "$base/reset" $admin $null) 200
Check "GET without token"              (Call GET  "$base/orders" $null $null) 401
Check "POST without token"             (Call POST "$base/orders" $null $order) 401
Check "garbage token"                  (Call GET  "$base/orders" "abc.def.ghi" $null) 401
Check "expired token"                  (Call GET  "$base/orders" $expired $null) 401
Check "wrong signature"                (Call GET  "$base/orders" $badSig $null) 401
Check "wrong audience"                 (Call GET  "$base/orders" $badAud $null) 401
Check "wrong issuer"                   (Call GET  "$base/orders" $badIss $null) 401

$c = Call POST "$base/orders" $user $order
Check "user POST (valid token)"        $c 201
$id = ($c.Content | ConvertFrom-Json).order.id

Check "user GET by id"                 (Call GET    "$base/orders/$id" $user $null) 200
Check "user PUT -> forbidden"          (Call PUT    "$base/orders/$id" $user '{"customerName":"X","quantity":6}') 403
Check "user DELETE -> forbidden"       (Call DELETE "$base/orders/$id" $user $null) 403
Check "user reset -> forbidden"        (Call POST   "$base/reset" $user $null) 403
Check "admin PUT"                      (Call PUT    "$base/orders/$id" $admin '{"customerName":"X","quantity":6}') 200
Check "admin DELETE"                   (Call DELETE "$base/orders/$id" $admin $null) 204
Check "admin reset (cleanup)"          (Call POST   "$base/reset" $admin $null) 200

"Failures: $script:fail"
if ($script:fail -gt 0) { exit 1 }

