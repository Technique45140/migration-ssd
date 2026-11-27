#Requires -RunAsAdministrator
# A lancer sur le NOUVEAU Windows, ancien SSD branché via le boîtier USB.
# Optionnel : -Source 'E:\' si la détection automatique échoue.
param([string]$Source)

if (-not $Source) {
    $Source = Get-PSDrive -PSProvider FileSystem |
        Where-Object { $_.Root -ne 'C:\' -and (Test-Path "$($_.Root)Migration\apps.json") } |
        Select-Object -First 1 -ExpandProperty Root
}
if (-not $Source) { throw "Ancien SSD introuvable (pas de dossier Migration). Est-il branché et déverrouillé (BitLocker) ?" }

$mig = Join-Path $Source 'Migration'
$oldProfile = Join-Path $Source ("Users\" + (Get-Content "$mig\utilisateur.txt").Trim())
if (-not (Test-Path $oldProfile)) { throw "Profil introuvable : $oldProfile" }
Write-Host "Source : $oldProfile" -ForegroundColor Cyan

Write-Host '1/3 Réinstallation des logiciels (long)...'
winget import -i "$mig\apps.json" --accept-package-agreements --accept-source-agreements --ignore-unavailable

Write-Host '2/3 Profils Wi-Fi...'
Get-ChildItem "$mig\wifi\*.xml" | ForEach-Object { netsh wlan add profile filename="$($_.FullName)" user=all | Out-Null }

Write-Host '3/3 Copie des fichiers utilisateur...'
# Destination via GetFolderPath : suit une éventuelle redirection vers OneDrive
$dossiers = @{
    Desktop   = [Environment]::GetFolderPath('Desktop')
    Documents = [Environment]::GetFolderPath('MyDocuments')
    Pictures  = [Environment]::GetFolderPath('MyPictures')
    Music     = [Environment]::GetFolderPath('MyMusic')
    Videos    = [Environment]::GetFolderPath('MyVideos')
    Favorites = [Environment]::GetFolderPath('Favorites')
    Downloads = Join-Path $env:USERPROFILE 'Downloads'
}
$log = Join-Path $env:USERPROFILE 'migration-copie.log'
foreach ($d in $dossiers.Keys) {
    $src = Join-Path $oldProfile $d
    if (-not (Test-Path $src)) { continue }
    # /XC /XN /XO : n'écrase jamais un fichier déjà présent sur le nouveau disque
    robocopy $src $dossiers[$d] /E /XJ /XC /XN /XO /R:1 /W:1 /NP /NFL /NDL /LOG+:$log | Out-Null
    $etat = if ($LASTEXITCODE -lt 8) { 'OK' } else { "ERREURS (voir $log)" }
    Write-Host ("  {0,-10} {1}" -f $d, $etat)
}

# Firefox : le profil (mots de passe, favoris) se déplace tel quel, contrairement à Chrome/Edge
$ffOld = Join-Path $oldProfile 'AppData\Roaming\Mozilla\Firefox'
$ffNew = Join-Path $env:APPDATA 'Mozilla\Firefox'
if (Test-Path $ffOld) {
    if (Test-Path "$ffNew\profiles.ini") {
        Write-Host "  Firefox    IGNORÉ : un profil existe déjà sur le nouveau PC. Supprimez $ffNew (Firefox fermé) et relancez." -ForegroundColor Yellow
    } else {
        robocopy $ffOld $ffNew /E /XJ /R:1 /W:1 /NP /NFL /NDL /LOG+:$log | Out-Null
        Write-Host ("  {0,-10} {1}" -f 'Firefox', $(if ($LASTEXITCODE -lt 8) { 'OK (mots de passe + favoris)' } else { "ERREURS (voir $log)" }))
    }
}

# AppData : copié À CÔTÉ (pas fusionné) pour ne pas réimporter les soucis de l'ancien Windows.
# On y pioche les réglages d'une appli au besoin (appli fermée, copier son sous-dossier).
$adOld = Join-Path $oldProfile 'AppData'
$adNew = Join-Path $env:USERPROFILE 'Ancien-AppData'
if (Test-Path $adOld) {
    robocopy $adOld $adNew /E /XJ /R:0 /W:0 /NP /NFL /NDL /LOG+:$log `
        /XD Temp Cache Caches 'Code Cache' GPUCache INetCache CrashDumps | Out-Null
    Write-Host ("  {0,-10} {1}" -f 'AppData', $(if ($LASTEXITCODE -lt 8) { "OK -> $adNew" } else { "ERREURS (voir $log)" }))
}

Write-Host "`nA reprendre à la main (voir $mig) :" -ForegroundColor Yellow
Write-Host '  - Chrome / Edge      : importer le fichier CSV de mots de passe exporté sur l''ancien PC, puis le SUPPRIMER'
Write-Host '  - logiciels.csv      : logiciels absents de winget'
Write-Host '  - imprimantes.csv    : imprimantes (+ ports-imprimantes.csv pour les IP)'
Write-Host '  - lecteurs-reseau.csv: lecteurs réseau à remapper'
Write-Host "Puis supprimez $mig (contient les mots de passe Wi-Fi en clair)."
