# 3-corriger-raccourcis.ps1
# Redirige vers C:\ les raccourcis (.lnk) qui pointent encore vers l'ancien SSD.
# Usage (PowerShell administrateur) :
#   & "C:\Migration SSD\3-corriger-raccourcis.ps1"              -> simulation, ne modifie rien
#   & "C:\Migration SSD\3-corriger-raccourcis.ps1" -Appliquer   -> applique les corrections

param(
    [string]$AncienneLettre = "F",
    [switch]$Appliquer
)

$ancien = ($AncienneLettre.TrimEnd(':','\') + ':\').ToUpper()

# Dossiers où chercher les raccourcis
$dossiers = @(
    [Environment]::GetFolderPath('Desktop'),
    [Environment]::GetFolderPath('CommonDesktopDirectory'),
    [Environment]::GetFolderPath('StartMenu'),
    [Environment]::GetFolderPath('CommonStartMenu'),
    "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique

# Convertit un chemin F:\... en C:\...
# F:\Users\<ancien nom>\xxx  ->  C:\Users\<nom actuel>\xxx  (le nom d'utilisateur peut avoir changé)
function Convertir([string]$chemin) {
    if ([string]::IsNullOrWhiteSpace($chemin)) { return $chemin }
    if (-not $chemin.ToUpper().StartsWith($ancien)) { return $chemin }
    $reste = $chemin.Substring($ancien.Length)
    if ($reste -match '^Users\\[^\\]+\\(.*)$') {
        return Join-Path $env:USERPROFILE $Matches[1]
    }
    return 'C:\' + $reste
}

$sauvegarde = "C:\Migration\Sauvegarde-raccourcis"
if ($Appliquer) { New-Item -ItemType Directory -Force -Path $sauvegarde | Out-Null }

$shell = New-Object -ComObject WScript.Shell
$corriges = @(); $introuvables = @()

foreach ($dossier in $dossiers) {
    Get-ChildItem -Path $dossier -Filter *.lnk -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
        $lnk = $shell.CreateShortcut($_.FullName)
        $cible = $lnk.TargetPath
        $concerne = ($cible, $lnk.WorkingDirectory, $lnk.IconLocation, $lnk.Arguments) -join '|'
        if ($concerne.ToUpper() -notlike "*$ancien*") { return }

        $nouvelleCible = Convertir $cible
        if ($nouvelleCible -and -not (Test-Path -LiteralPath $nouvelleCible)) {
            $introuvables += [pscustomobject]@{ Raccourci = $_.FullName; AncienneCible = $cible; CibleAttendue = $nouvelleCible }
            return
        }

        $corriges += [pscustomobject]@{ Raccourci = $_.Name; Avant = $cible; Apres = $nouvelleCible }
        if ($Appliquer) {
            Copy-Item -LiteralPath $_.FullName -Destination $sauvegarde -Force
            $lnk.TargetPath = $nouvelleCible
            $lnk.WorkingDirectory = Convertir $lnk.WorkingDirectory
            $lnk.Arguments = $lnk.Arguments -ireplace [regex]::Escape($ancien), 'C:\'
            if ($lnk.IconLocation) {
                $parts = $lnk.IconLocation -split ',', 2
                $icone = Convertir $parts[0]
                if (Test-Path -LiteralPath $icone) { $lnk.IconLocation = (@($icone) + $parts[1..1]) -join ',' }
                else { $lnk.IconLocation = "$nouvelleCible,0" }
            }
            $lnk.Save()
        }
    }
}

Write-Host ""
if ($Appliquer) { Write-Host "=== Raccourcis CORRIGÉS ($($corriges.Count)) ===" -ForegroundColor Green }
else            { Write-Host "=== SIMULATION : raccourcis qui seraient corrigés ($($corriges.Count)) ===" -ForegroundColor Cyan }
$corriges | Format-Table -AutoSize -Wrap

Write-Host "=== À traiter à la main : la cible n'existe pas sur C: ($($introuvables.Count)) ===" -ForegroundColor Yellow
$introuvables | Format-List
if ($introuvables) {
    Write-Host "-> Logiciel pas encore réinstallé, ou installé ailleurs : réinstallez-le puis relancez ce script," -ForegroundColor Yellow
    Write-Host "   ou supprimez le raccourci et recréez-le depuis le menu Démarrer." -ForegroundColor Yellow
}
if ($Appliquer) { Write-Host "`nOriginaux sauvegardés dans : $sauvegarde" }
else { Write-Host "`nRien n'a été modifié. Relancez avec -Appliquer pour corriger." -ForegroundColor Cyan }
