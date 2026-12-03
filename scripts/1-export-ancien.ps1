#Requires -RunAsAdministrator
# Migration SSD - étape 1 : à lancer sur l'ANCIEN Windows (démarré sur l'ancien SSD).
# Tout est écrit dans C:\Migration, qu'on retrouvera ensuite via le boîtier USB.
# Optionnel : -Utilisateur 'nom' si la détection de l'utilisateur connecté se trompe.
# Optionnel : -Resultat 'chemin.txt' écrit le récapitulatif (clés BitLocker, points à reprendre),
# champs séparés par des tabulations ; utilisé par l'assistant fenêtré.
# Code retour : 0 = tout est OK, 2 = terminé avec des points à reprendre.
param([string]$Utilisateur, [string]$Resultat)

$Version = '1.2.1'
$out = 'C:\Migration'
$aReprendre = @()
$clesBitLocker = @()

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

Write-Host "Migration SSD $Version - export de l'ancien poste" -ForegroundColor Cyan
$cible = Get-UtilisateurCible $Utilisateur
Write-Host "Utilisateur : $($cible.Nom)  (profil $($cible.Profil))" -ForegroundColor Cyan
if ($cible.Nom -ne $env:USERNAME) {
    Write-Host "  Élévation faite avec le compte $env:USERNAME : l'export porte bien sur $($cible.Nom)." -ForegroundColor Yellow
}
New-Item -ItemType Directory -Force "$out\wifi" | Out-Null

Write-Host '1/5 Logiciels (winget)...'
winget export -o "$out\apps.json" --accept-source-agreements | Out-Null
if ($LASTEXITCODE -ne 0 -or -not (Test-Path "$out\apps.json")) {
    $aReprendre += "Export winget en erreur (code $LASTEXITCODE) : la restauration réinstallera ce qu'elle peut, le reste est dans logiciels.csv."
}

Write-Host '2/5 Liste complète des logiciels installés...'
# Inclut ceux que winget ne sait pas réinstaller : à reprendre à la main
$keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
if ($cible.Sid) { $keys += "Registry::HKEY_USERS\$($cible.Sid)\Software\Microsoft\Windows\CurrentVersion\Uninstall\*" }
Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object DisplayName |
    Sort-Object DisplayName -Unique | Select-Object DisplayName, DisplayVersion, Publisher |
    Export-Csv "$out\logiciels.csv" -NoTypeInformation -Encoding UTF8

Write-Host '3/5 Profils Wi-Fi (mots de passe en clair : supprimer C:\Migration après usage)...'
netsh wlan export profile key=clear folder="$out\wifi" | Out-Null

Write-Host '4/5 Imprimantes et lecteurs réseau...'
Get-Printer | Select-Object Name, DriverName, PortName, Shared |
    Export-Csv "$out\imprimantes.csv" -NoTypeInformation -Encoding UTF8
Get-PrinterPort | Where-Object PrinterHostAddress | Select-Object Name, PrinterHostAddress |
    Export-Csv "$out\ports-imprimantes.csv" -NoTypeInformation -Encoding UTF8
# Lecteurs réseau lus dans la ruche de l'utilisateur connecté (la session admin ne les voit pas)
$reseau = if ($cible.Sid) { "Registry::HKEY_USERS\$($cible.Sid)\Network" } else { 'HKCU:\Network' }
Get-ChildItem $reseau -ErrorAction SilentlyContinue |
    ForEach-Object { [pscustomobject]@{ Lettre = $_.PSChildName; Chemin = $_.GetValue('RemotePath') } } |
    Export-Csv "$out\lecteurs-reseau.csv" -NoTypeInformation -Encoding UTF8

# Nom du DOSSIER de profil (peut différer du nom de compte, ex. compte Microsoft)
Split-Path $cible.Profil -Leaf | Set-Content "$out\utilisateur.txt"
$Version | Set-Content "$out\version.txt"

Write-Host '5/5 BitLocker...'
if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
    # Volumes FIXES uniquement (les clés USB BitLocker To Go ne font pas partie du SSD)
    $fixes = @(Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter } | ForEach-Object { "$($_.DriveLetter):" })
    foreach ($v in @(Get-BitLockerVolume -MountPoint $fixes -ErrorAction SilentlyContinue)) {
        if ($v.VolumeStatus -eq 'FullyDecrypted') {
            Write-Host "  $($v.MountPoint) non chiffré"
            continue
        }
        $key = ($v.KeyProtector | Where-Object KeyProtectorType -eq 'RecoveryPassword').RecoveryPassword
        Write-Host "`nATTENTION : le volume $($v.MountPoint) est chiffré BitLocker. Branché en USB, il demandera cette clé :" -ForegroundColor Yellow
        if ($key) {
            Write-Host "  $key" -ForegroundColor Yellow
            foreach ($k in @($key)) { $clesBitLocker += [pscustomobject]@{ Volume = $v.MountPoint; Cle = $k } }
        }
        else {
            Write-Host '  AUCUNE clé de récupération trouvée sur ce volume : désactivez BitLocker avant de changer de disque.' -ForegroundColor Red
            $aReprendre += "Volume $($v.MountPoint) chiffré sans clé de récupération : désactiver BitLocker avant la migration."
        }
        Write-Host '  Notez-la ailleurs que sur ce disque (papier, téléphone).' -ForegroundColor Yellow
    }
} else {
    Write-Host '  BitLocker non disponible sur cette édition de Windows : rien à noter.'
}

# Chrome/Edge chiffrent les mots de passe avec la clé de CETTE installation Windows :
# copier leurs fichiers ne marche pas, il faut un export CSV depuis le navigateur.
Write-Host "`nA FAIRE A LA MAIN avant d'éteindre (enregistrez les CSV dans $out) :" -ForegroundColor Yellow
Write-Host '  Edge   : edge://settings/passwords  -> ... -> Exporter les mots de passe'
Write-Host '  Chrome : chrome://password-manager/settings -> Exporter les mots de passe'
Write-Host '  (Inutile si vous êtes connecté au navigateur avec la synchro des mots de passe active.)'
Write-Host '  Firefox : rien à faire, le script de restauration copie le profil.'

Write-Host "`nContenu de $out :" -ForegroundColor Green
Get-ChildItem $out | Format-Table Name, Length -AutoSize

$code = if ($aReprendre) { 2 } else { 0 }
if ($Resultat) {
    # Une information par ligne, champs séparés par des tabulations (même principe que le script 2)
    try {
        $net = { param($x) ([string]$x) -replace '[\t\r\n]+', ' ' }
        $lignes = @("Version`t$Version", "Code`t$code", "Migration`t$out")
        foreach ($c in $clesBitLocker) { $lignes += "BitLocker`t$(& $net $c.Volume)`t$(& $net $c.Cle)" }
        foreach ($r in $aReprendre) { $lignes += "Reprendre`t$(& $net $r)" }
        [IO.File]::WriteAllLines($Resultat, [string[]]$lignes, (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

Write-Host '=== RÉCAPITULATIF ===' -ForegroundColor Cyan
if ($aReprendre) {
    $aReprendre | ForEach-Object { Write-Host "  À reprendre : $_" -ForegroundColor Yellow }
} else {
    Write-Host '  Export terminé sans erreur.' -ForegroundColor Green
}
exit $code
