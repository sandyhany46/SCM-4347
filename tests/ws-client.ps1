param(
    [string]$Resource = "4347-R1",
    [string]$Url = "ws://localhost:5001/ws",
    [int]$Seconds = 90,
    [string]$Token = ""
)
$ws = [System.Net.WebSockets.ClientWebSocket]::new()
if ($Token) { $ws.Options.SetRequestHeader("Authorization", "Bearer $Token") }
$ws.ConnectAsync([Uri]$Url, [Threading.CancellationToken]::None).Wait()
Write-Host "Connected to $Url"

$msg = '{"action":"subscribe","resourceId":"' + $Resource + '"}'
$bytes = [Text.Encoding]::UTF8.GetBytes($msg)
$ws.SendAsync([ArraySegment[byte]]::new($bytes), [Net.WebSockets.WebSocketMessageType]::Text, $true, [Threading.CancellationToken]::None).Wait()
Write-Host "Sent: $msg"

$deadline = (Get-Date).AddSeconds($Seconds)
while ($ws.State -eq [Net.WebSockets.WebSocketState]::Open -and (Get-Date) -lt $deadline) {
    $buf = New-Object byte[] 4096
    $task = $ws.ReceiveAsync([ArraySegment[byte]]::new($buf), [Threading.CancellationToken]::None)
    while (-not $task.Wait(500)) {
        if ((Get-Date) -ge $deadline) { break }
    }
    if (-not $task.IsCompleted) { break }
    $res = $task.Result
    if ($res.MessageType -eq [Net.WebSockets.WebSocketMessageType]::Close) { break }
    Write-Host ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), [Text.Encoding]::UTF8.GetString($buf, 0, $res.Count))
}
$ws.Abort()
Write-Host "Closed."

