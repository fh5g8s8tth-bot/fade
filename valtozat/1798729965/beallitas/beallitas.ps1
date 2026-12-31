# A Fade beállítója. Végigkérdezi, ami a Spotifyhoz kell, és mindent ezen a gépen hagy. Újra is futtatható:
# ami már megvan, azt kihagyja, és ha a Soloist hamarosan lejár, frisset kér.
param(
    [string]$Letoltesek = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path,
    [string]$SoloistAdat = "$env:LOCALAPPDATA\soloist\data",
    [string]$Asztal = [Environment]::GetFolderPath('Desktop'),
    # Próbához: nem nyit böngészőt, és a végén nem indítja el a Fade-et.
    [switch]$Csendben
)
$ErrorActionPreference = 'Stop'
$fade = Split-Path -Parent $PSScriptRoot
$soloist = Join-Path $fade 'soloist'
$exe = Join-Path $soloist 'soloist.exe'
$azonosito = Join-Path $fade 'spotify-azonosito.txt'
$cim = 'http://127.0.0.1:8898/callback'

function Write-Step([string]$text) { Write-Host ''; Write-Host $text -ForegroundColor Green }
function Open-Page([string]$url) { Write-Host "  Megnyitom: $url"; if (-not $Csendben) { Start-Process $url } }

# Hány napig jó még ez a Soloist. A Spotify minden kiadása a készítésétől 90 napig működik.
function Get-DaysLeft([string]$path) {
    if ((& $path --version | Out-String) -notmatch 'build (\d{9,11})') { return 0 }
    $end = [DateTimeOffset]::FromUnixTimeSeconds([long]$Matches[1]).AddDays(90)
    return [int][Math]::Floor(($end - [DateTimeOffset]::UtcNow).TotalDays)
}
# Csak a Spotify saját, érintetlen programját fogadja el.
function Test-FromSpotify([string]$path) {
    $sign = Get-AuthenticodeSignature -LiteralPath $path
    return $sign.Status -eq 'Valid' -and $sign.SignerCertificate.Subject -match 'O=Spotify AB'
}
# A letöltött csomagból a helyére teszi a Soloistot. Akkor mond igazat, ha sikerült.
function Install-FromZip([IO.FileInfo]$zip) {
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('fade-' + [Guid]::NewGuid().ToString('N'))
    try {
        try { Expand-Archive -LiteralPath $zip.FullName -DestinationPath $temp } catch { return $false }
        $found = Get-ChildItem -LiteralPath $temp -Recurse -Filter 'soloist.exe' | Select-Object -First 1
        if (-not $found) { return $false }
        if (-not (Test-FromSpotify $found.FullName)) { Write-Host '  Ez a fájl nem a Spotify aláírt programja, nem használom.' -ForegroundColor Yellow; return $false }
        if ((Get-DaysLeft $found.FullName) -lt 1) { Write-Host '  Ez a letöltött változat már lejárt, újabb kell.' -ForegroundColor Yellow; return $false }
        New-Item -ItemType Directory -Force $soloist | Out-Null
        Copy-Item -Path (Join-Path $found.DirectoryName '*') -Destination $soloist -Recurse -Force
        return $true
    } finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Host 'FADE - beállítás' -ForegroundColor Green
if (-not (Test-Path -LiteralPath (Join-Path $fade 'Fade.exe'))) {
    Write-Host 'Nem találom mellettem a Fade.exe fájlt. Előbb csomagold ki az egész mappát a zipből, és onnan indíts el.' -ForegroundColor Yellow
    exit 1
}
if (Get-Process -Name 'Fade' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $fade 'Fade.exe') }) {
    Write-Host 'Zárd be a Fade-et, és magától folytatom.' -ForegroundColor Yellow
    while (Get-Process -Name 'Fade' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $fade 'Fade.exe') }) { Start-Sleep -Seconds 1 }
}

Write-Step '1. A Soloist, a Spotify saját lejátszója (ez adja a hangot)'
# Előbb az aláírás, mert a napokat maga a program mondja meg.
$left = if ((Test-Path -LiteralPath $exe) -and (Test-FromSpotify $exe)) { Get-DaysLeft $exe } else { 0 }
if ($left -gt 14) {
    Write-Host "  Megvan, még $left napig jó."
} else {
    $asked = $false
    $tried = @{}
    while ($true) {
        # A legfrissebb letöltött csomag, akárhányadik példány. Amelyik nem volt jó, azt nem próbálja újra.
        $zip = Get-ChildItem -LiteralPath $Letoltesek, $fade -Filter 'soloist_release_windows_x86_64*.zip' -File -ErrorAction SilentlyContinue |
            Where-Object { -not $tried[$_.FullName + $_.Length] } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($zip) {
            Write-Host "  Megjött: $($zip.Name)"
            if (Install-FromZip $zip) { break }
            $tried[$zip.FullName + $zip.Length] = $true
        } elseif (-not $asked) {
            $asked = $true
            Write-Host '  A Spotify oldaláról kell letölteni, a továbbadását ők nem engedik.'
            Open-Page 'https://soloist-builds.spotifycdn.com/soloist_release_windows_x86_64.zip'
            Write-Host "  Várom a letöltést ide: $Letoltesek"
            Write-Host '  Ha megérkezett, magától folytatom.'
        }
        Start-Sleep -Seconds 2
    }
    Write-Host "  Kész, $(Get-DaysLeft $exe) napig jó. Utána futtasd újra ezt a beállítót." 
}

Write-Step '2. A saját Spotify-azonosítód (Client ID)'
$id = if (Test-Path -LiteralPath $azonosito) { (Get-Content -LiteralPath $azonosito -Raw).Trim() } else { '' }
if ($id -match '^[0-9a-fA-F]{32}$') {
    Write-Host '  Megvan.'
} else {
    Open-Page 'https://developer.spotify.com/dashboard'
    Write-Host '  Lépj be a Spotify-fiókoddal, és nyomd meg a "Create app" gombot.'
    Write-Host '  App name és App description: bármi lehet, például Fade.'
    Write-Host "  Redirect URI, pontosan így: $cim"
    if (-not $Csendben) { try { Set-Clipboard $cim; Write-Host '  (Ezt már a vágólapra tettem, ott csak be kell illesztened.)' } catch { } }
    Write-Host '  Fogadd el a feltételeket, majd "Save". Utána az oldalon ott lesz a Client ID, azt másold ki.'
    while ($true) {
        $id = "$(Read-Host '  Illeszd be ide a Client ID-t, és nyomj Entert')".Trim()
        if ($id -match '^[0-9a-fA-F]{32}$') { break }
        Write-Host '  Ez nem jó: a Client ID 32 jel, csak számok és a-f betűk.' -ForegroundColor Yellow
    }
    [IO.File]::WriteAllText($azonosito, $id)
    Write-Host '  Elmentve.'
}

Write-Step '3. A Soloist kulcsa'
if (Test-Path -LiteralPath (Join-Path $SoloistAdat 'credentials\api_key')) {
    Write-Host '  Megvan.'
} else {
    Open-Page 'https://developer.spotify.com/dashboard/soloist'
    Write-Host '  Kérj egy kulcsot (Generate), és másold ki. Ez titkos, senkinek ne add oda.'
    Write-Host '  Beillesztéskor nem látszik semmi, ez így jó: jobb kattintás vagy Ctrl+V, aztán Enter.'
    while ($true) {
        & $exe setup-api-key --data-dir $SoloistAdat
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath (Join-Path $SoloistAdat 'credentials\api_key'))) { break }
        Write-Host '  Nem sikerült elmenteni, próbáld újra.' -ForegroundColor Yellow
    }
}

Write-Step '4. Ikon az asztalra'
$link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $Asztal 'Fade.lnk'))
$link.TargetPath = Join-Path $fade 'Fade.exe'
$link.WorkingDirectory = $fade
$link.IconLocation = Join-Path $fade 'Fade.ico'
$link.Save()
Write-Host '  Kész.'

Write-Step 'Minden megvan. Már csak két dolog van hátra, ezeket is csak egyszer kell:'
Write-Host '  - A Fade-ben kattints a "Bejelentkezés" szóra, és engedélyezd a böngészőben.'
Write-Host '  - Nyisd meg a Spotifyt a telefonodon, ugyanazon a wifin, és az eszközök közül válaszd ki: Fade.'
if (-not $Csendben) {
    Read-Host '  Nyomj Entert, és elindítom a Fade-et' | Out-Null
    Start-Process -FilePath (Join-Path $fade 'Fade.exe') -WorkingDirectory $fade
}
