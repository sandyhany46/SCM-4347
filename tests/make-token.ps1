param(
    [ValidateSet("admin","user")][string]$Role = "user",
    [string]$Subject = "demo-user",
    [int]$ExpiresInMinutes = 60,
    [string]$Issuer = "scm-4347-issuer",
    [string]$Audience = "scm-4347-order-api",
    [string]$Secret = $env:JWT_SECRET
)
if (-not $Secret -or $Secret.Length -lt 32) { throw "Set JWT_SECRET (min 32 chars) or pass -Secret" }

function ConvertTo-B64Url([byte[]]$bytes) {
    [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+','-').Replace('/','_')
}

$now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$header  = @{ alg = "HS256"; typ = "JWT" } | ConvertTo-Json -Compress
$payload = @{ sub = $Subject; role = $Role; iss = $Issuer; aud = $Audience; iat = $now; exp = $now + ($ExpiresInMinutes * 60) } | ConvertTo-Json -Compress

$h = ConvertTo-B64Url ([Text.Encoding]::UTF8.GetBytes($header))
$p = ConvertTo-B64Url ([Text.Encoding]::UTF8.GetBytes($payload))
$signingInput = ($h, $p) -join '.'
$hmac = [Security.Cryptography.HMACSHA256]::new([Text.Encoding]::UTF8.GetBytes($Secret))
$sig = ConvertTo-B64Url ($hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($signingInput)))
($signingInput, $sig) -join '.'
