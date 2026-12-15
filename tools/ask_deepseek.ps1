param(
    [Parameter(Mandatory=$true, Position=0)]
    [string]$Prompt,
    [string]$System = "You are a senior Android ROM porting engineer helping with Redmi K90 Ultra (warsaw) ColorOS 17 / MuneotOS.",
    [string]$Model = ""
)

$apiKey = $env:DEEPSEEK_API_KEY
if (-not $apiKey) { $apiKey = [Environment]::GetEnvironmentVariable("DEEPSEEK_API_KEY", "User") }
if (-not $apiKey) { $apiKey = [Environment]::GetEnvironmentVariable("DEEPSEEK_API_KEY", "Machine") }
if (-not $apiKey) {
    Write-Error "DEEPSEEK_API_KEY is not set in User/Machine environment variables."
    exit 1
}

$baseUrl = $env:DEEPSEEK_BASE_URL
if (-not $baseUrl) { $baseUrl = [Environment]::GetEnvironmentVariable("DEEPSEEK_BASE_URL", "User") }
if (-not $baseUrl) { $baseUrl = "https://api.deepseek.com" }
$baseUrl = $baseUrl.TrimEnd("/")
if ($baseUrl -notmatch "/chat/completions$") {
    if ($baseUrl -notmatch "/v1$") { $baseUrl = "$baseUrl/v1" }
    $endpoint = "$baseUrl/chat/completions"
} else {
    $endpoint = $baseUrl
}

if (-not $Model) {
    $Model = $env:DEEPSEEK_MODEL
    if (-not $Model) { $Model = [Environment]::GetEnvironmentVariable("DEEPSEEK_MODEL", "User") }
    if (-not $Model) { $Model = "deepseek-chat" }
}

$bodyObj = @{
    model = $Model
    messages = @(
        @{ role = "system"; content = $System },
        @{ role = "user"; content = $Prompt }
    )
    temperature = 0.2
}
$jsonBody = $bodyObj | ConvertTo-Json -Depth 5 -Compress
$bytes = [System.Text.Encoding]::UTF8.GetBytes($jsonBody)

$headers = @{
    "Authorization" = "Bearer $apiKey"
    "Content-Type"  = "application/json; charset=utf-8"
}

$resp = Invoke-RestMethod -Uri $endpoint -Method Post -Headers $headers -Body $bytes -TimeoutSec 120
if ($resp.choices -and $resp.choices.Count -gt 0) {
    $msg = $resp.choices[0].message
    if ($msg.reasoning_content) {
        Write-Output "=== REASONING ==="
        Write-Output $msg.reasoning_content
        Write-Output "=== ANSWER ==="
    }
    Write-Output $msg.content
} else {
    Write-Error "Empty response from DeepSeek API."
    exit 2
}
