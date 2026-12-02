#Requires -RunAsAdministrator
# Migration SSD - étape 2 : à lancer sur le NOUVEAU Windows, ancien SSD branché via le boîtier USB.
# Optionnel : -Source 'E:\'         si la détection automatique de l'ancien SSD échoue.
# Optionnel : -Utilisateur 'nom'     si la détection de l'utilisateur connecté se trompe.
# Optionnel : -AxisanteSeulement     pour ne faire que la récupération Axisanté (étape 4).
# Optionnel : -RaccourcisSeulement   pour ne faire que la correction des raccourcis (étape 5).
# Optionnel : -Confirme              mode sans questions : pas de « OUI » avant Axisanté,
#                                    et pas de proposition d'effacer le dossier Migration.
# Code retour : 0 = tout est OK, 2 = terminé avec des points à reprendre, 1 = arrêt sur erreur.
param([string]$Source, [string]$Utilisateur, [switch]$AxisanteSeulement, [switch]$RaccourcisSeulement, [switch]$Confirme)

$Version = '1.0.0'
$toutFaire = -not ($AxisanteSeulement -or $RaccourcisSeulement)
$recap = New-Object System.Collections.Generic.List[object]
function Noter([string]$etape, [bool]$ok, [string]$detail) {
    $recap.Add([pscustomobject]@{ Etape = $etape; OK = $ok; Detail = $detail })
}

# Utilisateur réellement connecté (propriétaire de l'Explorateur dans cette session),
# et pas le compte qui a validé l'élévation administrateur.
function Get-UtilisateurCible([string]$Nom) {
    $domaine = $null
    if (-not $Nom) {
        $session = (Get-Process -Id $PID).SessionId
        $explorer = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" |
            Where-Object SessionId -eq $session | Select-Object -First 1
        if ($explorer) {
            $o = Invoke-CimMethod -InputObject $explorer -MethodName GetOwner
            if ($o.ReturnValue -eq 0) { $Nom = $o.User; $domaine = $o.Domain }
        }
        if (-not $Nom) { $Nom = $env:USERNAME }
    }
    $sid = $null
    try {
        $compte = if ($domaine) { "$domaine\$Nom" } else { $Nom }
        $sid = (New-Object Security.Principal.NTAccount($compte)).Translate([Security.Principal.SecurityIdentifier]).Value
    } catch { }
    $profil = if ($sid) { (Get-CimInstance Win32_UserProfile -Filter "SID='$sid'").LocalPath }
    if (-not $profil) { $profil = Join-Path (Split-Path $env:USERPROFILE) $Nom }
    [pscustomobject]@{ Nom = $Nom; Sid = $sid; Profil = $profil }
}

# Dossier connu de l'utilisateur cible (suit une redirection OneDrive), lu dans SA ruche.
function Get-DossierUtilisateur([string]$valeur, [string]$defaut) {
    $chemin = $null
    if ($cible.Sid) {
        $cle = Get-Item "Registry::HKEY_USERS\$($cible.Sid)\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders" -ErrorAction SilentlyContinue
        if ($cle) { $chemin = $cle.GetValue($valeur, $null, 'DoNotExpandEnvironmentNames') }
    }
    if (-not $chemin) { return Join-Path $cible.Profil $defaut }
    # Variables de l'utilisateur cible (%USERPROFILE%, %OneDrive%...) et non celles du compte admin
    $vars = @{ USERPROFILE = $cible.Profil }
    foreach ($cleEnv in 'Environment', 'Volatile Environment') {
        $k = Get-Item "Registry::HKEY_USERS\$($cible.Sid)\$cleEnv" -ErrorAction SilentlyContinue
        if ($k) { foreach ($n in $k.GetValueNames()) { if ($n -and -not $vars.ContainsKey($n)) { $vars[$n] = [string]$k.GetValue($n) } } }
    }
    $chemin = [regex]::Replace($chemin, '%([^%]+)%', {
        param($m)
        if ($vars.ContainsKey($m.Groups[1].Value)) { $vars[$m.Groups[1].Value] } else { $m.Value }
    })
    if ($chemin -match '%[^%]+%') {
        # Variable inconnue de l'utilisateur cible : on ne prend pas celle du compte admin
        return Join-Path $cible.Profil $defaut
    }
    return $chemin
}

Write-Host "Migration SSD $Version - restauration sur le nouveau poste" -ForegroundColor Cyan

if (-not $Source) {
    $Source = Get-PSDrive -PSProvider FileSystem |
        Where-Object { $_.Root -ne 'C:\' -and (Test-Path "$($_.Root)Migration\utilisateur.txt") } |
        Select-Object -First 1 -ExpandProperty Root
}
if (-not $Source -and -not $toutFaire) {
    # Dossier Migration déjà supprimé : on reconnaît l'ancien SSD à son \Windows et \Users
    $Source = Get-PSDrive -PSProvider FileSystem |
        Where-Object { $_.Root -ne 'C:\' -and (Test-Path "$($_.Root)Windows") -and (Test-Path "$($_.Root)Users") } |
        Select-Object -First 1 -ExpandProperty Root
}
if (-not $Source) { throw "Ancien SSD introuvable (pas de dossier Migration). Est-il branché et déverrouillé (BitLocker) ?" }
$Source = $Source.TrimEnd('\')
if ($Source -notmatch ':$') { $Source += ':' }
$Source += '\'

$cible = Get-UtilisateurCible $Utilisateur
$mig = Join-Path $Source 'Migration'
$oldUser = if (Test-Path "$mig\utilisateur.txt") { (Get-Content "$mig\utilisateur.txt" | Select-Object -First 1).Trim() } else { Split-Path $cible.Profil -Leaf }
$oldProfile = Join-Path $Source "Users\$oldUser"
$log = Join-Path $cible.Profil 'migration-copie.log'
$appDataCible = Get-DossierUtilisateur 'AppData' 'AppData\Roaming'

Write-Host "Ancien SSD  : $Source  (profil $oldUser)" -ForegroundColor Cyan
if (Test-Path "$mig\version.txt") {
    $versionExport = (Get-Content "$mig\version.txt" | Select-Object -First 1).Trim()
    if ($versionExport -ne $Version) {
        Write-Host "  Export fait avec la version $versionExport, restauration en $Version." -ForegroundColor Yellow
    }
}
Write-Host "Utilisateur : $($cible.Nom)  (profil $($cible.Profil))" -ForegroundColor Cyan
if ($cible.Nom -ne $env:USERNAME) {
    Write-Host "  Élévation faite avec le compte $env:USERNAME : les fichiers vont bien dans le profil de $($cible.Nom)." -ForegroundColor Yellow
}

if ($toutFaire) {
    if (-not (Test-Path $oldProfile)) { throw "Profil introuvable sur l'ancien SSD : $oldProfile" }

    Write-Host '1/5 Réinstallation des logiciels (long)...'
    if (-not (Test-Path "$mig\apps.json")) {
        Noter 'Logiciels' $false "pas de liste winget à l'export : réinstaller à partir de $mig\logiciels.csv"
    } else {
        winget import -i "$mig\apps.json" --accept-package-agreements --accept-source-agreements --ignore-unavailable
        if ($LASTEXITCODE -eq 0) { Noter 'Logiciels' $true 'réinstallés' }
        else { Noter 'Logiciels' $false "certains n'ont pas pu être installés : comparer avec $mig\logiciels.csv" }
    }
    if ($cible.Nom -ne $env:USERNAME) {
        Noter 'Logiciels' $false "installés depuis le compte $env:USERNAME : un logiciel installé « pour l'utilisateur seulement » peut manquer à $($cible.Nom)"
    }

    Write-Host '2/5 Profils Wi-Fi...'
    $nbWifi = 0; $koWifi = 0
    Get-ChildItem "$mig\wifi\*.xml" -ErrorAction SilentlyContinue | ForEach-Object {
        netsh wlan add profile filename="$($_.FullName)" user=all | Out-Null
        if ($LASTEXITCODE -eq 0) { $nbWifi++ } else { $koWifi++ }
    }
    Noter 'Wi-Fi' ($koWifi -eq 0) "$nbWifi profil(s) ajouté(s)$(if ($koWifi) { ", $koWifi en échec" })"

    Write-Host '3/5 Copie des fichiers utilisateur...'
    $dossiers = [ordered]@{
        Desktop   = Get-DossierUtilisateur 'Desktop'     'Desktop'
        Documents = Get-DossierUtilisateur 'Personal'    'Documents'
        Pictures  = Get-DossierUtilisateur 'My Pictures' 'Pictures'
        Music     = Get-DossierUtilisateur 'My Music'    'Music'
        Videos    = Get-DossierUtilisateur 'My Video'    'Videos'
        Favorites = Get-DossierUtilisateur 'Favorites'   'Favorites'
        Downloads = Get-DossierUtilisateur '{374DE290-123F-4565-9164-39C4925E467B}' 'Downloads'
    }
    foreach ($d in $dossiers.Keys) {
        $src = Join-Path $oldProfile $d
        if (-not (Test-Path $src)) { continue }
        # /XC /XN /XO : n'écrase jamais un fichier déjà présent sur le nouveau disque
        robocopy $src $dossiers[$d] /E /XJ /XC /XN /XO /R:1 /W:1 /NP /NDL /LOG+:$log | Out-Null
        $ok = $LASTEXITCODE -lt 8
        Write-Host ("  {0,-10} {1}" -f $d, $(if ($ok) { 'OK' } else { "ERREURS (voir $log)" }))
        Noter "Fichiers $d" $ok $(if ($ok) { "-> $($dossiers[$d])" } else { "erreurs de copie, voir $log" })
    }

    # Firefox : le profil (mots de passe, favoris) se déplace tel quel, contrairement à Chrome/Edge
    $ffOld = Join-Path $oldProfile 'AppData\Roaming\Mozilla\Firefox'
    $ffNew = Join-Path $appDataCible 'Mozilla\Firefox'
    if (Test-Path $ffOld) {
        if (Test-Path "$ffNew\profiles.ini") {
            Noter 'Firefox' $false "ignoré : un profil existe déjà. Supprimez $ffNew (Firefox fermé) et relancez."
        } else {
            robocopy $ffOld $ffNew /E /XJ /R:1 /W:1 /NP /NDL /LOG+:$log | Out-Null
            Noter 'Firefox' ($LASTEXITCODE -lt 8) $(if ($LASTEXITCODE -lt 8) { 'mots de passe et favoris copiés' } else { "erreurs, voir $log" })
        }
    }

    # AppData : copié À CÔTÉ (pas fusionné) pour ne pas réimporter les soucis de l'ancien Windows.
    $adOld = Join-Path $oldProfile 'AppData'
    $adNew = Join-Path $cible.Profil 'Ancien-AppData'
    if (Test-Path $adOld) {
        robocopy $adOld $adNew /E /XJ /R:0 /W:0 /NP /NDL /LOG+:$log `
            /XD Temp Cache Caches 'Code Cache' GPUCache INetCache CrashDumps | Out-Null
        Noter 'Ancien AppData' ($LASTEXITCODE -lt 8) $(if ($LASTEXITCODE -lt 8) { "-> $adNew" } else { "erreurs, voir $log" })
    }
}

# ---------------------------------------------------------------------------
# 4/5 Axisanté : récupère les dossiers AxiSoftware de l'ancien SSD
#   <ancien>\Program Files\AxiSoftware        -> C:\Program Files\AxiSoftware
#   <ancien>\Program Files (x86)\AxiSoftware  -> C:\Program Files (x86)\AxiSoftware
#   <ancien>\ProgramData\Axi*                 -> C:\ProgramData\Axi*
# Seuls les dossiers Axi* de ProgramData sont copiés. Les fichiers de l'ancien poste
# REMPLACENT ceux du nouveau, après sauvegarde vérifiée du contenu actuel.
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

    $ouvert = Get-Process -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'Axi*' -or ($_.Path -and $_.Path -like '*\AxiSoftware\*') }

    if (-not $axi) {
        Write-Host '  Axisanté non trouvé sur l''ancien SSD : étape ignorée.'
    } elseif ($ouvert) {
        Noter 'Axisanté' $false 'non fait : Axisanté est ouvert. Fermez-le puis relancez avec -AxisanteSeulement.'
    } else {
        Write-Host '  Dossiers qui vont REMPLACER ceux du nouveau poste :' -ForegroundColor Yellow
        $axi | ForEach-Object { Write-Host "    $($_.Src)  ->  $($_.Dst)" -ForegroundColor Yellow }
        Write-Host '  Le nouveau poste doit avoir la MÊME version d''Axisanté que l''ancien.' -ForegroundColor Yellow
        $reponse = if ($Confirme) { 'OUI' } else { Read-Host '  Tapez OUI pour continuer' }
        if ($reponse -cne 'OUI') {
            Noter 'Axisanté' $false 'annulé à la demande'
        } else {
            # Services Axisanté seulement (exécutable dans AxiSoftware ou nom explicite)
            $services = @(Get-CimInstance Win32_Service | Where-Object {
                $_.State -eq 'Running' -and ($_.PathName -like '*\AxiSoftware\*' -or $_.Name -like '*Axisant*' -or $_.DisplayName -like '*Axisant*')
            })
            $services | ForEach-Object { Write-Host "  Arrêt du service $($_.Name)"; Stop-Service -Name $_.Name -Force -ErrorAction SilentlyContinue }

            # Sauvegarde réservée aux Administrateurs et à SYSTEM (données de santé)
            $sauvegardeAxi = "C:\Sauvegarde-Axisante-$(Get-Date -Format 'yyyyMMdd-HHmm')"
            New-Item -ItemType Directory -Force -Path $sauvegardeAxi | Out-Null
            icacls $sauvegardeAxi /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
            $sauvegardeOk = ($LASTEXITCODE -eq 0)
            if (-not $sauvegardeOk) { Write-Host '  Impossible de protéger le dossier de sauvegarde.' -ForegroundColor Red }
            foreach ($a in $axi) {
                if (-not $sauvegardeOk -or -not (Test-Path $a.Dst)) { continue }
                robocopy $a.Dst (Join-Path $sauvegardeAxi $a.Dst.Substring(3)) /E /XJ /R:1 /W:1 /NP /NDL /LOG+:$log | Out-Null
                if ($LASTEXITCODE -ge 8) { $sauvegardeOk = $false }
            }

            if (-not $sauvegardeOk) {
                Noter 'Axisanté' $false "ARRÊTÉ : la sauvegarde protégée du nouveau poste a échoué (voir $log). Rien n'a été remplacé."
            } else {
                $toutOk = $true
                foreach ($a in $axi) {
                    # /COPY:DAT : les fichiers prennent les droits du dossier du nouveau poste
                    # (posés par l'installeur Axisanté), pas ceux des comptes de l'ancien Windows.
                    robocopy $a.Src $a.Dst /E /XJ /COPY:DAT /R:1 /W:1 /NP /NDL /LOG+:$log | Out-Null
                    $ok = $LASTEXITCODE -lt 8
                    if (-not $ok) { $toutOk = $false }
                    Write-Host ("  {0}  ->  {1}  : {2}" -f $a.Src, $a.Dst, $(if ($ok) { 'OK' } else { 'ERREURS' }))
                }
                Noter 'Axisanté' $toutOk $(if ($toutOk) { "copié ; ancien contenu du nouveau poste dans $sauvegardeAxi. Vérifiez les derniers dossiers patients." } else { "erreurs de copie, voir $log ; sauvegarde dans $sauvegardeAxi" })
            }
            $services | ForEach-Object { Start-Service -Name $_.Name -ErrorAction SilentlyContinue }
        }
    }
}

# ---------------------------------------------------------------------------
# 5/5 Raccourcis : tout doit pointer vers C:\, plus rien vers l'ancien SSD.
# ---------------------------------------------------------------------------
if ($toutFaire -or $RaccourcisSeulement) {
    Write-Host "5/5 Raccourcis (redirection de $Source vers C:\)..."

    function Convertir-Chemin([string]$chemin) {
        if ([string]::IsNullOrWhiteSpace($chemin)) { return $chemin }
        if ($chemin.StartsWith($Source, 'OrdinalIgnoreCase')) { $reste = $chemin.Substring($Source.Length) }
        elseif ($chemin.StartsWith('C:\', 'OrdinalIgnoreCase')) { $reste = $chemin.Substring(3) }
        else { return $chemin }
        $prefixe = "Users\$oldUser"
        if ($reste -ieq $prefixe) { return $cible.Profil }
        if ($reste.StartsWith("$prefixe\", 'OrdinalIgnoreCase')) { return Join-Path $cible.Profil $reste.Substring($prefixe.Length + 1) }
        return 'C:\' + $reste
    }

    $barreTaches = Join-Path $appDataCible 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
    $dossiersLnk = @(
        (Get-DossierUtilisateur 'Desktop' 'Desktop'),
        [Environment]::GetFolderPath('CommonDesktopDirectory'),
        (Get-DossierUtilisateur 'Start Menu' 'AppData\Roaming\Microsoft\Windows\Start Menu'),
        [Environment]::GetFolderPath('CommonStartMenu'),
        $barreTaches
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique

    $sauvegardeLnk = Join-Path $cible.Profil 'Sauvegarde-raccourcis'
    $wsh = New-Object -ComObject WScript.Shell
    $nbCorriges = 0; $nbEpingles = 0; $aTraiter = @()

    foreach ($fichier in (Get-ChildItem -LiteralPath $dossiersLnk -Filter *.lnk -Recurse -ErrorAction SilentlyContinue)) {
        $lnk = $wsh.CreateShortcut($fichier.FullName)
        $cibleLnk = $lnk.TargetPath
        if ([string]::IsNullOrWhiteSpace($cibleLnk)) { continue }   # raccourcis spéciaux (applis du Store...)

        $nouvelle = Convertir-Chemin $cibleLnk
        $champs = ($cibleLnk, $lnk.WorkingDirectory, $lnk.IconLocation, $lnk.Arguments) -join '|'
        $aModifier = ($nouvelle -ne $cibleLnk) -or ($champs.IndexOf($Source, [StringComparison]::OrdinalIgnoreCase) -ge 0)

        if (-not (Test-Path -LiteralPath $nouvelle -ErrorAction SilentlyContinue)) {
            if ($aModifier -or $cibleLnk -like 'C:\*') { $aTraiter += "$($fichier.Name) -> attendu : $nouvelle" }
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
        if ($fichier.FullName.StartsWith($barreTaches, 'OrdinalIgnoreCase')) { $nbEpingles++ }
        Write-Host "  OK  $($fichier.Name)  ->  $nouvelle" -ForegroundColor Green
    }
    Noter 'Raccourcis' $true "$nbCorriges corrigé(s)$(if ($nbCorriges) { ", originaux dans $sauvegardeLnk" })"
    if ($nbEpingles) { Noter 'Raccourcis' $true "$nbEpingles épingle(s) de la barre des tâches corrigée(s) : si l'icône ne s'ouvre pas, désépinglez-la et réépinglez-la" }
    foreach ($t in $aTraiter) { Noter 'Raccourcis' $false "cassé (logiciel absent de C:) : $t" }
}

# ---------------------------------------------------------------------------
# Récapitulatif
# ---------------------------------------------------------------------------
Write-Host "`n=== RÉCAPITULATIF (Migration SSD $Version) ===" -ForegroundColor Cyan
foreach ($r in $recap) {
    if ($r.OK) { Write-Host ("  OK          {0,-18} {1}" -f $r.Etape, $r.Detail) -ForegroundColor Green }
    else       { Write-Host ("  À REPRENDRE {0,-18} {1}" -f $r.Etape, $r.Detail) -ForegroundColor Yellow }
}

if ($toutFaire) {
    Write-Host "`nA reprendre à la main (voir $mig) :" -ForegroundColor Yellow
    Write-Host '  - Chrome / Edge      : importer le fichier CSV de mots de passe exporté sur l''ancien PC'
    Write-Host '  - logiciels.csv      : logiciels absents de winget'
    Write-Host '  - imprimantes.csv    : imprimantes (+ ports-imprimantes.csv pour les IP)'
    Write-Host '  - lecteurs-reseau.csv: lecteurs réseau à remapper'
    Write-Host "`n$mig contient les mots de passe Wi-Fi (et navigateurs) EN CLAIR." -ForegroundColor Yellow
    $reste = @($recap | Where-Object { -not $_.OK })
    $reponse = if ($Confirme -or $reste) { '' } else { Read-Host 'Une fois les CSV importés, tapez SUPPRIMER pour effacer ce dossier maintenant (Entrée = plus tard)' }
    if ($reponse -ceq 'SUPPRIMER') {
        Remove-Item -LiteralPath $mig -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path $mig) { Write-Host "  Suppression incomplète : effacez $mig à la main." -ForegroundColor Yellow }
        else { Write-Host "  $mig supprimé." -ForegroundColor Green }
    } elseif ($reste) {
        Write-Host "  Des points restent à reprendre : $mig est conservé. Supprimez-le une fois tout vérifié." -ForegroundColor Yellow
    } else {
        Write-Host "  Pensez à supprimer $mig plus tard." -ForegroundColor Yellow
    }
}
Write-Host "`nTest final : éjectez l'ancien SSD et ouvrez chaque raccourci du Bureau." -ForegroundColor Cyan
if ($recap | Where-Object { -not $_.OK }) { exit 2 }
exit 0
