#Requires -RunAsAdministrator
# A lancer sur le NOUVEAU Windows, ancien SSD branché via le boîtier USB.
# Optionnel : -Source 'E:\'        si la détection automatique échoue.
# Optionnel : -AxisanteSeulement    pour ne faire que la récupération Axisanté (étape 4).
# Optionnel : -RaccourcisSeulement  pour ne faire que la correction des raccourcis (étape 5).
param([string]$Source, [switch]$AxisanteSeulement, [switch]$RaccourcisSeulement)

$toutFaire = -not ($AxisanteSeulement -or $RaccourcisSeulement)

if (-not $Source) {
    $Source = Get-PSDrive -PSProvider FileSystem |
        Where-Object { $_.Root -ne 'C:\' -and (Test-Path "$($_.Root)Migration\apps.json") } |
        Select-Object -First 1 -ExpandProperty Root
}
if (-not $Source -and -not $toutFaire) {
    # Dossier Migration déjà supprimé : on reconnaît l'ancien SSD à son \Windows et \Users
    $Source = Get-PSDrive -PSProvider FileSystem |
        Where-Object { $_.Root -ne 'C:\' -and (Test-Path "$($_.Root)Windows") -and (Test-Path "$($_.Root)Users") } |
        Select-Object -First 1 -ExpandProperty Root
}
if (-not $Source) { throw "Ancien SSD introuvable (pas de dossier Migration). Est-il branché et déverrouillé (BitLocker) ?" }
$Source = $Source.TrimEnd('\') + '\'
Write-Host "Ancien SSD : $Source" -ForegroundColor Cyan

$mig = Join-Path $Source 'Migration'
$oldUser = if (Test-Path "$mig\utilisateur.txt") { (Get-Content "$mig\utilisateur.txt").Trim() } else { $env:USERNAME }
$oldProfile = Join-Path $Source "Users\$oldUser"
$log = Join-Path $env:USERPROFILE 'migration-copie.log'

if ($toutFaire) {
    if (-not (Test-Path $oldProfile)) { throw "Profil introuvable : $oldProfile" }
    Write-Host "Profil source : $oldProfile" -ForegroundColor Cyan

    Write-Host '1/5 Réinstallation des logiciels (long)...'
    winget import -i "$mig\apps.json" --accept-package-agreements --accept-source-agreements --ignore-unavailable

    Write-Host '2/5 Profils Wi-Fi...'
    Get-ChildItem "$mig\wifi\*.xml" | ForEach-Object { netsh wlan add profile filename="$($_.FullName)" user=all | Out-Null }

    Write-Host '3/5 Copie des fichiers utilisateur...'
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
}

# ---------------------------------------------------------------------------
# 4/5 Axisanté : récupère les dossiers AxiSoftware de l'ancien SSD
#   <ancien>\Program Files\AxiSoftware        -> C:\Program Files\AxiSoftware
#   <ancien>\Program Files (x86)\AxiSoftware  -> C:\Program Files (x86)\AxiSoftware
#   <ancien>\ProgramData\Axi*                 -> C:\ProgramData\Axi*
# ("Programmes" dans l'Explorateur français = "Program Files" sur le disque.)
# Seuls les dossiers Axi* de ProgramData sont copiés : copier tout ProgramData
# réimporterait les réglages de l'ancien Windows (Defender, pilotes, caches...).
# Les fichiers de l'ancien poste REMPLACENT ceux du nouveau ; le contenu actuel
# du nouveau poste est d'abord sauvegardé dans C:\Sauvegarde-Axisante-<date>.
# ---------------------------------------------------------------------------
if ($toutFaire -or $AxisanteSeulement) {
    Write-Host '4/5 Axisanté...'
    $axi = @()
    foreach ($pf in 'Program Files', 'Program Files (x86)') {
        $p = Join-Path $Source "$pf\AxiSoftware"
        if (Test-Path $p) { $axi += [pscustomobject]@{ Src = $p; Dst = "C:\$pf\AxiSoftware" } }
    }
    Get-ChildItem (Join-Path $Source 'ProgramData') -Directory -Filter 'Axi*' -Force -ErrorAction SilentlyContinue |
        ForEach-Object { $axi += [pscustomobject]@{ Src = $_.FullName; Dst = "C:\ProgramData\$($_.Name)" } }

    if (-not $axi) {
        Write-Host '  Axisanté non trouvé sur l''ancien SSD : étape ignorée.'
    } elseif (Get-Process | Where-Object { $_.Name -like 'Axi*' -or ($_.Path -and $_.Path -like '*\AxiSoftware\*') }) {
        Write-Host '  ARRÊT : Axisanté est ouvert sur ce poste. Fermez-le puis relancez avec -AxisanteSeulement.' -ForegroundColor Red
    } else {
        # Services Axisanté éventuels (moteur de base de données...) : arrêtés pendant la copie
        $services = Get-CimInstance Win32_Service |
            Where-Object { $_.State -eq 'Running' -and ($_.Name -like 'Axi*' -or $_.DisplayName -like '*Axi*' -or $_.PathName -like '*AxiSoftware*') }
        $services | ForEach-Object { Write-Host "  Arrêt du service $($_.Name)"; Stop-Service -Name $_.Name -Force -ErrorAction SilentlyContinue }

        $sauvegardeAxi = "C:\Sauvegarde-Axisante-$(Get-Date -Format 'yyyyMMdd-HHmm')"
        foreach ($a in $axi) {
            if (Test-Path $a.Dst) {
                $bk = Join-Path $sauvegardeAxi ($a.Dst.Substring(3))
                robocopy $a.Dst $bk /E /XJ /R:1 /W:1 /NP /NFL /NDL /LOG+:$log | Out-Null
            }
            # /COPY:DATS : conserve aussi les droits d'accès des dossiers Axisanté
            robocopy $a.Src $a.Dst /E /XJ /COPY:DATS /R:1 /W:1 /NP /NFL /NDL /LOG+:$log | Out-Null
            $etat = if ($LASTEXITCODE -lt 8) { 'OK' } else { "ERREURS (voir $log)" }
            Write-Host ("  {0}  ->  {1}  : {2}" -f $a.Src, $a.Dst, $etat)
        }
        if (Test-Path $sauvegardeAxi) { Write-Host "  Ancien contenu du nouveau poste sauvegardé dans $sauvegardeAxi" }

        $services | ForEach-Object { Start-Service -Name $_.Name -ErrorAction SilentlyContinue }
        Write-Host '  Ouvrez Axisanté et vérifiez les dossiers patients récents avant de rendre le poste.' -ForegroundColor Yellow
    }
}

# ---------------------------------------------------------------------------
# 5/5 Raccourcis : tout doit pointer vers C:\, plus rien vers l'ancien SSD.
# Les raccourcis copiés visent l'ancien C:\ ; quand la cible manque, Windows
# les "répare" vers l'ancien SSD ($Source). On les ramène sur C:\, et on adapte
# C:\Users\<ancien nom> si le nom d'utilisateur a changé.
# ---------------------------------------------------------------------------
if ($toutFaire -or $RaccourcisSeulement) {
    Write-Host "5/5 Raccourcis (redirection de $Source vers C:\)..."

    function Convertir-Chemin([string]$chemin) {
        if ([string]::IsNullOrWhiteSpace($chemin)) { return $chemin }
        if ($chemin.StartsWith($Source, 'OrdinalIgnoreCase')) { $reste = $chemin.Substring($Source.Length) }
        elseif ($chemin.StartsWith('C:\', 'OrdinalIgnoreCase')) { $reste = $chemin.Substring(3) }
        else { return $chemin }
        $prefixe = "Users\$oldUser"
        if ($reste -ieq $prefixe) { return $env:USERPROFILE }
        if ($reste.StartsWith("$prefixe\", 'OrdinalIgnoreCase')) { return Join-Path $env:USERPROFILE $reste.Substring($prefixe.Length + 1) }
        return 'C:\' + $reste
    }

    $dossiersLnk = @(
        [Environment]::GetFolderPath('Desktop'),
        [Environment]::GetFolderPath('CommonDesktopDirectory'),
        [Environment]::GetFolderPath('StartMenu'),
        [Environment]::GetFolderPath('CommonStartMenu'),
        "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique

    $sauvegardeLnk = Join-Path $env:USERPROFILE 'Sauvegarde-raccourcis'
    $wsh = New-Object -ComObject WScript.Shell
    $nbCorriges = 0; $aTraiter = @()

    foreach ($fichier in (Get-ChildItem -Path $dossiersLnk -Filter *.lnk -Recurse -ErrorAction SilentlyContinue)) {
        $lnk = $wsh.CreateShortcut($fichier.FullName)
        $cible = $lnk.TargetPath
        if ([string]::IsNullOrWhiteSpace($cible)) { continue }   # raccourcis spéciaux (applis du Store...)

        $nouvelle = Convertir-Chemin $cible
        $champs = ($cible, $lnk.WorkingDirectory, $lnk.IconLocation, $lnk.Arguments) -join '|'
        $aModifier = ($nouvelle -ne $cible) -or ($champs.IndexOf($Source, [StringComparison]::OrdinalIgnoreCase) -ge 0)

        if (-not (Test-Path -LiteralPath $nouvelle -ErrorAction SilentlyContinue)) {
            if ($aModifier -or $cible -like 'C:\*') { $aTraiter += "$($fichier.Name)  ->  attendu : $nouvelle" }
            continue
        }
        if (-not $aModifier) { continue }

        New-Item -ItemType Directory -Force -Path $sauvegardeLnk | Out-Null
        Copy-Item -LiteralPath $fichier.FullName -Destination $sauvegardeLnk -Force
        $lnk.TargetPath = $nouvelle
        $lnk.WorkingDirectory = Convertir-Chemin $lnk.WorkingDirectory
        $lnk.Arguments = $lnk.Arguments -ireplace [regex]::Escape($Source), 'C:\'
        if ($lnk.IconLocation) {
            $parts = $lnk.IconLocation -split ',', 2
            $icone = Convertir-Chemin $parts[0]
            $lnk.IconLocation = if ($icone -and (Test-Path -LiteralPath $icone -ErrorAction SilentlyContinue)) {
                (@($icone) + $parts[1..1]) -join ','
            } else { "$nouvelle,0" }
        }
        $lnk.Save()
        $nbCorriges++
        Write-Host "  OK  $($fichier.Name)  ->  $nouvelle" -ForegroundColor Green
    }
    Write-Host "  Raccourcis corrigés : $nbCorriges$(if ($nbCorriges) { " (originaux dans $sauvegardeLnk)" })"
    if ($aTraiter) {
        Write-Host '  Raccourcis cassés (logiciel absent de C:) : réinstallez-le puis relancez avec -RaccourcisSeulement,' -ForegroundColor Yellow
        Write-Host '  ou supprimez le raccourci et recréez-le depuis le menu Démarrer :' -ForegroundColor Yellow
        $aTraiter | ForEach-Object { Write-Host "    - $_" -ForegroundColor Yellow }
    }
}

if ($toutFaire) {
    Write-Host "`nA reprendre à la main (voir $mig) :" -ForegroundColor Yellow
    Write-Host '  - Chrome / Edge      : importer le fichier CSV de mots de passe exporté sur l''ancien PC, puis le SUPPRIMER'
    Write-Host '  - logiciels.csv      : logiciels absents de winget'
    Write-Host '  - imprimantes.csv    : imprimantes (+ ports-imprimantes.csv pour les IP)'
    Write-Host '  - lecteurs-reseau.csv: lecteurs réseau à remapper'
    Write-Host "Puis supprimez $mig (contient les mots de passe Wi-Fi en clair)."
}
Write-Host "`nTest final : éjectez l'ancien SSD et ouvrez chaque raccourci du Bureau." -ForegroundColor Cyan
