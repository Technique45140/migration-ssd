#Requires -RunAsAdministrator
# A lancer sur l'ANCIEN Windows (démarré sur l'ancien SSD).
# Tout est écrit dans C:\Migration, qu'on retrouvera ensuite via le boîtier USB.
$out = 'C:\Migration'
New-Item -ItemType Directory -Force "$out\wifi" | Out-Null

Write-Host '1/5 Logiciels (winget)...'
winget export -o "$out\apps.json" --accept-source-agreements | Out-Null

Write-Host '2/5 Liste complète des logiciels installés...'
# Inclut ceux que winget ne sait pas réinstaller : à reprendre à la main
$keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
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
# HKCU et non Get-SmbMapping : la session admin ne voit pas les lecteurs de l'utilisateur
Get-ChildItem HKCU:\Network -ErrorAction SilentlyContinue |
    ForEach-Object { [pscustomobject]@{ Lettre = $_.PSChildName; Chemin = $_.GetValue('RemotePath') } } |
    Export-Csv "$out\lecteurs-reseau.csv" -NoTypeInformation -Encoding UTF8

$env:USERNAME | Set-Content "$out\utilisateur.txt"

Write-Host '5/5 BitLocker...'
$bl = Get-BitLockerVolume -MountPoint 'C:' -ErrorAction SilentlyContinue
if ($bl -and $bl.VolumeStatus -ne 'FullyDecrypted') {
    $key = ($bl.KeyProtector | Where-Object KeyProtectorType -eq 'RecoveryPassword').RecoveryPassword
    Write-Host "`nATTENTION : le disque est chiffré BitLocker. Branché en USB, il demandera cette clé :" -ForegroundColor Yellow
    Write-Host "  $key" -ForegroundColor Yellow
    Write-Host '  Notez-la ailleurs que sur ce disque (papier, téléphone).' -ForegroundColor Yellow
}

# Chrome/Edge chiffrent les mots de passe avec la clé de CETTE installation Windows :
# copier leurs fichiers ne marche pas, il faut un export CSV depuis le navigateur.
Write-Host "`nA FAIRE A LA MAIN avant d'éteindre (enregistrez les CSV dans $out) :" -ForegroundColor Yellow
Write-Host '  Edge   : edge://settings/passwords  -> ... -> Exporter les mots de passe'
Write-Host '  Chrome : chrome://password-manager/settings -> Exporter les mots de passe'
Write-Host '  (Inutile si vous êtes connecté au navigateur avec la synchro des mots de passe active.)'
Write-Host '  Firefox : rien à faire, le script de restauration copie le profil.'

Write-Host "`nTerminé. Contenu de $out :" -ForegroundColor Green
Get-ChildItem $out | Format-Table Name, Length -AutoSize
