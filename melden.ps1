# Kündigt neue Versionen auf Discord an und meldet neue Downloads. Verglichen wird mit dem letzten Stand (stand.json).
# "v2.5.0/" steht darin für eine angekündigte Version, "v2.5.0/Datei" für deren Downloads.
# GitHub zählt nur, wie oft eine Datei geladen wurde. Wer das war, ist nicht bekannt.
param([Parameter(Mandatory)][string]$Repo, [string]$Api = 'https://api.github.com', [string]$State = 'stand.json')
$ErrorActionPreference = 'Stop'
if (-not $env:DISCORD_WEBHOOK) { throw 'Das Geheimnis DISCORD_WEBHOOK fehlt.' }

# Eigene Ankündigung: Liegt nachricht.md im Repository, schickt ein Start von Hand (workflow_dispatch) genau diesen Text. Alle angepingt werden nur, wenn @everyone darin steht.
if ($env:GITHUB_EVENT_NAME -eq 'workflow_dispatch' -and (Test-Path 'nachricht.md')) {
    $text = [IO.File]::ReadAllText((Join-Path (Get-Location) 'nachricht.md')).Trim()
    if ($text.Length -gt 2000) { throw 'Die Nachricht ist länger als 2000 Zeichen.' }
    $ping = @(if ($text.Contains('@everyone')) { 'everyone' })
    $body = @{ content = $text; allowed_mentions = @{ parse = $ping } } | ConvertTo-Json -Depth 4
    $join = if ($env:DISCORD_WEBHOOK.Contains('?')) { '&' } else { '?' }
    $sent = Invoke-RestMethod ($env:DISCORD_WEBHOOK + $join + 'wait=true') -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -UserAgent 'XYZ-Studio'
    Write-Host "Ankündigung verschickt, Nachricht $($sent.id)"
    exit 0
}

$headers = @{ 'User-Agent' = 'XYZ-Studio'; Accept = 'application/vnd.github+json' }
if ($env:GH_TOKEN) { $headers.Authorization = "Bearer $env:GH_TOKEN" }
$now = @{}; $published = @()
for ($page = 1; ; $page++) {
    $releases = @(Invoke-RestMethod "$Api/repos/$Repo/releases?per_page=100&page=$page" -Headers $headers | ForEach-Object { $_ })
    foreach ($release in $releases) {
        if ($release.draft -or -not $release.assets) { continue }
        if (-not $release.prerelease) { $now["$($release.tag_name)/"] = 1; $published += $release }
        foreach ($file in $release.assets) { $now["$($release.tag_name)/$($file.name)"] = [long]$file.download_count }
    }
    if ($releases.Count -lt 100) { break }
}

$first = -not (Test-Path $State)
$before = @{}
if (-not $first) { (Get-Content $State -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $before[$_.Name] = [long]$_.Value } }

$downloads = 0; $total = 0; $updates = @{}
foreach ($key in $now.Keys) {
    $tag, $name = $key -split '/', 2
    if (-not $name) { continue }
    $new = [Math]::Max(0, $now[$key] - [long]$before[$key])
    if ($name -match '^Update-') { if ($new) { $updates[$tag] += $new } }
    elseif ($name -ne 'update.txt') { $downloads += $new; $total += $now[$key] }
}
$lines = @(); $mention = @()
$news = $published | Where-Object { -not $before.ContainsKey("$($_.tag_name)/") } | Sort-Object published_at | Select-Object -Last 1
if ($news) {
    # Eine neue Version bekommt eine eigene Nachricht mit @everyone. Die Downloads folgen beim nächsten Lauf.
    $title = if ($news.name) { $news.name } else { "XYZ Studio $($news.tag_name)" }
    $notes = (("$($news.body)" -replace "`r", '') -split "`n" | Where-Object { $_ -notmatch '^Zum Ausprobieren' }) -join "`n"
    $notes = $notes.Trim() -replace '@', ''
    if ($notes.Length -gt 1200) { $notes = $notes.Substring(0, 1200) + ' ...' }
    $file = $news.assets | Where-Object name -in 'XYZ.Studio.Test.exe', 'XYZ.Resolve.Test.exe' | Select-Object -First 1
    $link = if ($file) { "## [Testversion herunterladen](<$($file.browser_download_url)>)" } else { "## [Zum Download](<$($news.html_url)>)" }
    $lines = @("# $title ist da", '', $notes, '', $link, '-# Zum Testen brauchst du einen Key. Ab Version 2.5.0 kommt das Update von selbst.', '', '@everyone')
    $mention = @('everyone')
    $old = @{}; foreach ($key in $before.Keys) { $old[$key] = $before[$key] }
    foreach ($release in $published) { $old["$($release.tag_name)/"] = 1 }
    $now = $old
} elseif ($first) {
    $lines += "Die Download-Meldungen für XYZ Studio sind eingerichtet. Bisher: $total Downloads."
} else {
    if ($downloads) { $lines += "XYZ Studio wurde $(if ($downloads -eq 1) { 'einmal' } else { "$downloads-mal" }) heruntergeladen. Insgesamt: $total" }
    foreach ($tag in $updates.Keys | Sort-Object) { $lines += "Update ${tag}: $(if ($updates[$tag] -eq 1) { '1 PC hat' } else { "$($updates[$tag]) PCs haben" }) es geladen." }
}
if ($lines) {
    $body = @{ content = $lines -join "`n"; allowed_mentions = @{ parse = $mention } } | ConvertTo-Json -Depth 4
    # Schlägt das fehl, bleibt der alte Stand stehen und die Meldung kommt beim nächsten Mal.
    Invoke-RestMethod $env:DISCORD_WEBHOOK -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -UserAgent 'XYZ-Studio' | Out-Null
}
$sorted = [ordered]@{}
foreach ($key in $now.Keys | Sort-Object) { $sorted[$key] = $now[$key] }
$json = $sorted | ConvertTo-Json
if ($first -or $lines -or $now.Count -ne $before.Count) { [IO.File]::WriteAllText((Join-Path (Get-Location) $State), $json + "`n") }
Write-Host $(if ($lines) { $lines } else { 'Nichts Neues' })