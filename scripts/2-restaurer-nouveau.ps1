#Requires -RunAsAdministrator
# Migration SSD - étape 2 : à lancer sur le NOUVEAU Windows, ancien SSD branché via le boîtier USB.
#
# Options :
#   -Source 'E:\'              lettre de l'ancien SSD si la détection automatique échoue
#   -Utilisateur 'nom'         si la détection de l'utilisateur connecté se trompe
#   -Etapes A,B,...            étapes à faire (défaut : toutes), parmi :
#                              Logiciels, Wifi, Fichiers, Firefox, AppData, Imprimantes, Axisante, Raccourcis
#   -AxisanteSeulement         équivaut à -Etapes Axisante
#   -RaccourcisSeulement       équivaut à -Etapes Raccourcis
#   -Confirme                  mode sans questions : pas de « OUI » avant Axisanté,
#                              pas de proposition d'effacer le dossier Migration
#   -IgnorerEspace             continuer même si l'espace libre sur C: semble insuffisant
#   -ForcerVersionAxisante     copier Axisanté même si les versions diffèrent ou ne sont pas vérifiables
#   -Rapport 'chemin.html'     emplacement du rapport (défaut : Bureau de l'utilisateur)
#   -Resultat 'chemin.txt'     écrit aussi le récapitulatif, champs séparés par des tabulations
#                              (utilisé par l'assistant fenêtré)
#
# Code retour : 0 = tout est OK, 2 = terminé avec des points à reprendre, 1 = arrêt sur erreur.
param(
    [string]$Source, [string]$Utilisateur, [string[]]$Etapes,
    [switch]$AxisanteSeulement, [switch]$RaccourcisSeulement, [switch]$Confirme,
    [switch]$IgnorerEspace, [switch]$ForcerVersionAxisante,
    [string]$Rapport, [string]$Resultat
)

$Version = '1.1.0'
$debut = Get-Date

# ----------------------------------------------------------------- étapes
$toutes = 'Logiciels', 'Wifi', 'Fichiers', 'Firefox', 'AppData', 'Imprimantes', 'Axisante', 'Raccourcis'
$libelles = @{
    Logiciels = 'Réinstallation des logiciels (long)'; Wifi = 'Profils Wi-Fi'
    Fichiers = 'Fichiers utilisateur'; Firefox = 'Profil Firefox'; AppData = 'Ancien AppData (à côté)'
    Imprimantes = 'Imprimantes et lecteurs réseau'; Axisante = 'Axisanté'; Raccourcis = 'Raccourcis'
}
$demandees = @($Etapes | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($AxisanteSeulement) { $demandees += 'Axisante' }
if ($RaccourcisSeulement) { $demandees += 'Raccourcis' }
foreach ($e in $demandees) { if ($toutes -notcontains $e) { throw "Étape inconnue : $e (attendu : $($toutes -join ', '))" } }
$plan = if ($demandees) { @($toutes | Where-Object { $demandees -contains $_ }) } else { $toutes }
$toutFaire = $plan.Count -eq $toutes.Count
function Prevu([string]$e) { $plan -contains $e }
$numero = 0
function Debut-Etape([string]$e) {
    $script:numero++
    Write-Host ("Étape {0}/{1} : {2}" -f $script:numero, $plan.Count, $libelles[$e]) -ForegroundColor Cyan
}

# ----------------------------------------------------------------- récapitulatif
$recap = New-Object System.Collections.Generic.List[object]
function Noter([string]$etape, [bool]$ok, [string]$detail) {
    $recap.Add([pscustomobject]@{ Etape = $etape; OK = $ok; Detail = $detail })
    if (-not $ok) { Write-Host "  À REPRENDRE : $detail" -ForegroundColor Yellow }
}
$verifs = New-Object System.Collections.Generic.List[object]   # vérifications de copie (rapport)
$infos = [ordered]@{}                                          # informations générales (rapport)

function Taille([double]$octets) {
    if ($octets -ge 1GB) { return '{0:N1} Go' -f ($octets / 1GB) }
    if ($octets -ge 1MB) { return '{0:N0} Mo' -f ($octets / 1MB) }
    return '{0:N0} Ko' -f ($octets / 1KB)
}

# ----------------------------------------------------------------- utilisateur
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
    if ($chemin -match '%[^%]+%') { return Join-Path $cible.Profil $defaut }
    return $chemin
}

# ----------------------------------------------------------------- inventaire et vérification
# Liste des fichiers d'un dossier : chemin relatif -> taille. Ignore les points de jonction
# et liens (comme robocopy /XJ) et les dossiers exclus (comme robocopy /XD).
function Get-Inventaire([string]$racine, [string[]]$exclure = @()) {
    $res = @{}
    if (-not $racine -or -not (Test-Path -LiteralPath $racine)) { return $res }
    $base = (Get-Item -LiteralPath $racine -Force).FullName.TrimEnd('\').Length + 1
    $pile = New-Object System.Collections.Stack
    $pile.Push((Get-Item -LiteralPath $racine -Force))
    $reparse = [IO.FileAttributes]::ReparsePoint
    while ($pile.Count) {
        $dossier = $pile.Pop()
        try { $elements = $dossier.GetFileSystemInfos() } catch { continue }
        foreach ($el in $elements) {
            if ($el.Attributes -band $reparse) { continue }
            if ($el -is [IO.DirectoryInfo]) {
                if ($exclure -notcontains $el.Name) { $pile.Push($el) }
            } else {
                $res[$el.FullName.Substring($base)] = $el.Length
            }
        }
    }
    return $res
}
function Somme($inventaire) { [double](($inventaire.Values | Measure-Object -Sum).Sum) }

# Compare la source (inventaire fait avant copie) à la destination.
#  -Strict : chaque fichier doit être présent avec la même taille (Axisanté, Firefox).
#  sinon   : un fichier déjà présent avec une autre taille a été volontairement conservé.
function Verifier-Copie([string]$nom, $invSource, [string]$destination, [string[]]$exclure = @(), [switch]$Strict, [switch]$Indicatif) {
    $invDest = Get-Inventaire $destination $exclure
    $identiques = 0; $differents = @(); $manquants = @()
    foreach ($rel in $invSource.Keys) {
        if (-not $invDest.ContainsKey($rel)) { $manquants += $rel }
        elseif ($invDest[$rel] -eq $invSource[$rel]) { $identiques++ }
        else { $differents += $rel }
    }
    $ok = ($manquants.Count -eq 0) -and (-not $Strict -or $differents.Count -eq 0)
    if ($Indicatif) { $ok = $true }
    $verifs.Add([pscustomobject]@{
        Nom = $nom; Source = $invSource.Count; Taille = Somme $invSource; Identiques = $identiques
        Conserves = $(if ($Strict) { 0 } else { $differents.Count })
        Manquants = $manquants.Count + $(if ($Strict) { $differents.Count } else { 0 })
        Exemples = @($manquants + $(if ($Strict) { $differents } else { @() }) | Select-Object -First 10)
        OK = $ok; Indicatif = [bool]$Indicatif
    })
    $msg = "{0} fichier(s) vérifié(s) : {1} identiques" -f $invSource.Count, $identiques
    if (-not $Strict -and $differents.Count) { $msg += ", $($differents.Count) déjà présent(s) conservé(s)" }
    if ($manquants.Count) { $msg += ", $($manquants.Count) manquant(s)" }
    if ($Strict -and $differents.Count) { $msg += ", $($differents.Count) de taille différente" }
    Write-Host "  Vérification $nom : $msg" -ForegroundColor $(if ($ok) { 'Green' } else { 'Yellow' })
    return [pscustomobject]@{ OK = $ok; Message = $msg }
}

# ----------------------------------------------------------------- Axisanté : versions
# Versions des .exe d'un dossier AxiSoftware : chemin relatif -> FileVersion
function Get-VersionsExe([string]$dossier) {
    $res = @{}
    if (-not (Test-Path -LiteralPath $dossier)) { return $res }
    $base = (Get-Item -LiteralPath $dossier).FullName.TrimEnd('\').Length + 1
    Get-ChildItem -LiteralPath $dossier -Recurse -Filter *.exe -File -ErrorAction SilentlyContinue | ForEach-Object {
        $v = $_.VersionInfo.FileVersion
        if ($v) { $res[$_.FullName.Substring($base)] = $v.Trim() }
    }
    return $res
}
function Version-Principale($versions) {
    $cle = $versions.Keys | Where-Object { $_ -notmatch '\\' -and $_ -like '*Axi*' } | Sort-Object | Select-Object -First 1
    if (-not $cle) { $cle = $versions.Keys | Where-Object { $_ -notmatch '\\' } | Sort-Object | Select-Object -First 1 }
    if ($cle) { return "$($versions[$cle]) ($cle)" }
    return 'inconnue'
}

# ----------------------------------------------------------------- rapport HTML
function H([string]$t) { [System.Net.WebUtility]::HtmlEncode($t) }
function Ecrire-Rapport([string]$chemin, [bool]$arret) {
    $nbKo = @($recap | Where-Object { -not $_.OK }).Count
    $etat = if ($arret) { 'Arrêtée sur une erreur' } elseif ($nbKo) { "Terminée, $nbKo point(s) à reprendre" } else { 'Terminée sans erreur' }
    $classe = if ($arret) { 'ko' } elseif ($nbKo) { 'warn' } else { 'ok' }
    $s = New-Object System.Text.StringBuilder
    [void]$s.Append(@"
<!doctype html><html lang="fr"><head><meta charset="utf-8"><title>Rapport de migration - $(H $env:COMPUTERNAME)</title>
<style>
body{font:15px/1.5 "Segoe UI",system-ui,sans-serif;color:#1b1b1b;max-width:960px;margin:24px auto;padding:0 20px}
h1{font-size:26px;margin:0 0 4px}h2{font-size:18px;margin:28px 0 8px;border-bottom:2px solid #1b1b1b;padding-bottom:4px}
.etat{display:inline-block;padding:6px 12px;font-weight:700;color:#fff;margin:10px 0}
.ok{background:#2f7a4a}.warn{background:#b07a12}.ko{background:#c8371e}
table{border-collapse:collapse;width:100%;font-size:14px}th,td{text-align:left;padding:6px 8px;border-bottom:1px solid #ddd;vertical-align:top}
th{border-bottom:2px solid #1b1b1b}td.n{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
.mute{color:#666;font-size:13px}code{font-size:12px;overflow-wrap:anywhere}
@media print{body{margin:0}.etat{-webkit-print-color-adjust:exact;print-color-adjust:exact}}
</style></head><body>
<h1>Rapport de migration du poste $(H $env:COMPUTERNAME)</h1>
<div class="mute">Migration SSD $Version &middot; $(H ($debut.ToString('dd/MM/yyyy HH:mm'))) &rarr; $(H ((Get-Date).ToString('HH:mm')))</div>
<div class="etat $classe">$(H $etat)</div>
<h2>Poste</h2><table>
"@)
    foreach ($k in $infos.Keys) { [void]$s.Append("<tr><th style='width:30%'>$(H $k)</th><td>$(H ([string]$infos[$k]))</td></tr>") }
    [void]$s.Append('</table><h2>Résultat par étape</h2><table><tr><th>Étape</th><th>État</th><th>Détail</th></tr>')
    foreach ($r in $recap) {
        $e = if ($r.OK) { '<span style="color:#2f7a4a;font-weight:700">OK</span>' } else { '<span style="color:#b07a12;font-weight:700">À reprendre</span>' }
        [void]$s.Append("<tr><td>$(H $r.Etape)</td><td>$e</td><td>$(H $r.Detail)</td></tr>")
    }
    [void]$s.Append('</table>')
    if ($verifs.Count) {
        [void]$s.Append('<h2>Vérification des copies</h2><table><tr><th>Dossier</th><th class="n">Fichiers</th><th class="n">Taille</th><th class="n">Identiques</th><th class="n">Déjà présents conservés</th><th class="n">Manquants ou différents</th></tr>')
        foreach ($v in $verifs) {
            $nom = H $v.Nom; if ($v.Indicatif) { $nom += ' <span class="mute">(indicatif)</span>' }
            [void]$s.Append("<tr><td>$nom</td><td class='n'>$($v.Source)</td><td class='n'>$(H (Taille $v.Taille))</td><td class='n'>$($v.Identiques)</td><td class='n'>$($v.Conserves)</td><td class='n'>$($v.Manquants)</td></tr>")
            if ($v.Exemples.Count -and -not $v.Indicatif) {
                [void]$s.Append("<tr><td colspan='6' class='mute'>Exemples : <code>$(H ($v.Exemples -join ' ; '))</code></td></tr>")
            }
        }
        [void]$s.Append('</table><p class="mute">« Déjà présents conservés » : fichiers qui existaient sur le nouveau poste et n''ont volontairement pas été écrasés. Ancien AppData : les fichiers ouverts ou verrouillés ne sont pas copiés, la vérification est indicative.</p>')
    }
    if ($script:absents) {
        [void]$s.Append("<h2>Logiciels de l'ancien poste absents du nouveau ($($script:absents.Count))</h2><p class='mute'>Comparaison des noms ; certains ont pu changer de nom en se mettant à jour.</p><table><tr><th>Logiciel</th><th>Version sur l'ancien poste</th><th>Éditeur</th></tr>")
        foreach ($l in $script:absents) { [void]$s.Append("<tr><td>$(H $l.DisplayName)</td><td>$(H $l.DisplayVersion)</td><td>$(H $l.Publisher)</td></tr>") }
        [void]$s.Append('</table>')
    }
    [void]$s.Append(@"
<h2>À faire</h2><ul>
<li>Importer dans Chrome / Edge le fichier CSV des mots de passe, puis le supprimer.</li>
<li>Éjecter l'ancien SSD et ouvrir chaque raccourci du Bureau.</li>
<li>Supprimer le dossier <code>Migration</code> de l'ancien SSD (mots de passe Wi-Fi en clair) s'il existe encore.</li>
<li>Conserver l'ancien SSD en lieu sûr quelques semaines, puis l'effacer de façon sécurisée.</li>
</ul><p class="mute">Journal détaillé des copies : <code>$(H $log)</code></p></body></html>
"@)
    try {
        $dir = Split-Path $chemin
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::WriteAllText($chemin, $s.ToString(), (New-Object System.Text.UTF8Encoding($true)))
        return $true
    } catch { Write-Host "  Rapport non écrit : $($_.Exception.Message)" -ForegroundColor Yellow; return $false }
}

# =================================================================== DÉROULEMENT
$arret = $false
$log = $null
$cible = $null
try {
    Write-Host "Migration SSD $Version - restauration sur le nouveau poste" -ForegroundColor Cyan

    # Le dossier Migration est indispensable pour ces étapes ; les autres savent s'en passer
    $besoinMigration = (Prevu 'Logiciels') -or (Prevu 'Wifi') -or (Prevu 'Imprimantes')
    if (-not $Source) {
        $Source = Get-PSDrive -PSProvider FileSystem |
            Where-Object { $_.Root -ne 'C:\' -and (Test-Path "$($_.Root)Migration\utilisateur.txt") } |
            Select-Object -First 1 -ExpandProperty Root
    }
    if (-not $Source -and -not $besoinMigration) {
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
    if ($besoinMigration -and -not (Test-Path "$mig\utilisateur.txt")) { throw "Dossier $mig absent : faites l'export sur l'ancien poste, ou ne choisissez pas Logiciels, Wi-Fi ni Imprimantes." }
    $oldUser = if (Test-Path "$mig\utilisateur.txt") { (Get-Content "$mig\utilisateur.txt" | Select-Object -First 1).Trim() } else { Split-Path $cible.Profil -Leaf }
    $oldProfile = Join-Path $Source "Users\$oldUser"
    $log = Join-Path $cible.Profil 'migration-copie.log'
    $appDataCible = Get-DossierUtilisateur 'AppData' 'AppData\Roaming'

    $infos['Ancien SSD'] = "$Source (profil $oldUser)"
    $infos['Utilisateur restauré'] = "$($cible.Nom) ($($cible.Profil))"
    $infos['Compte administrateur utilisé'] = $env:USERNAME
    $infos['Étapes'] = ($plan | ForEach-Object { $libelles[$_] }) -join ', '

    Write-Host "Ancien SSD  : $Source  (profil $oldUser)" -ForegroundColor Cyan
    if (Test-Path "$mig\version.txt") {
        $versionExport = (Get-Content "$mig\version.txt" | Select-Object -First 1).Trim()
        $infos['Version de l''export'] = $versionExport
        if ($versionExport -ne $Version) { Write-Host "  Export fait avec la version $versionExport, restauration en $Version." -ForegroundColor Yellow }
    }
    Write-Host "Utilisateur : $($cible.Nom)  (profil $($cible.Profil))" -ForegroundColor Cyan
    if ($cible.Nom -ne $env:USERNAME) {
        Write-Host "  Élévation faite avec le compte $env:USERNAME : les fichiers vont bien dans le profil de $($cible.Nom)." -ForegroundColor Yellow
    }
    if (((Prevu 'Fichiers') -or (Prevu 'Firefox') -or (Prevu 'AppData')) -and -not (Test-Path $oldProfile)) {
        throw "Profil introuvable sur l'ancien SSD : $oldProfile (précisez -Utilisateur ou vérifiez Migration\utilisateur.txt)"
    }

    # ------------------------------------------------------------- préparation des copies
    $dossiers = [ordered]@{
        Desktop   = Get-DossierUtilisateur 'Desktop'     'Desktop'
        Documents = Get-DossierUtilisateur 'Personal'    'Documents'
        Pictures  = Get-DossierUtilisateur 'My Pictures' 'Pictures'
        Music     = Get-DossierUtilisateur 'My Music'    'Music'
        Videos    = Get-DossierUtilisateur 'My Video'    'Videos'
        Favorites = Get-DossierUtilisateur 'Favorites'   'Favorites'
        Downloads = Get-DossierUtilisateur '{374DE290-123F-4565-9164-39C4925E467B}' 'Downloads'
    }
    $exclAppData = 'Temp', 'Cache', 'Caches', 'Code Cache', 'GPUCache', 'INetCache', 'CrashDumps'
    $ffOld = Join-Path $oldProfile 'AppData\Roaming\Mozilla\Firefox'
    $ffNew = Join-Path $appDataCible 'Mozilla\Firefox'
    $adOld = Join-Path $oldProfile 'AppData'
    $adNew = Join-Path $cible.Profil 'Ancien-AppData'
    $axi = @()
    foreach ($pf in 'Program Files', 'Program Files (x86)') {
        $p = Join-Path $Source "$pf\AxiSoftware"
        if (Test-Path $p) { $axi += [pscustomobject]@{ Src = $p; Dst = "C:\$pf\AxiSoftware"; Programme = $true } }
    }
    Get-ChildItem (Join-Path $Source 'ProgramData') -Directory -Filter 'Axi*' -Force -ErrorAction SilentlyContinue |
        ForEach-Object { $axi += [pscustomobject]@{ Src = $_.FullName; Dst = "C:\ProgramData\$($_.Name)"; Programme = $false } }

    # ------------------------------------------------------------- espace disque
    $copies = @(Prevu 'Fichiers'; Prevu 'Firefox'; Prevu 'AppData'; Prevu 'Axisante') -contains $true
    $inv = @{}
    if ($copies -or (Prevu 'Logiciels')) {
        Write-Host 'Calcul de l''espace nécessaire...'
        $besoin = 0.0
        if (Prevu 'Fichiers') {
            foreach ($d in $dossiers.Keys) { $inv["Fichiers $d"] = Get-Inventaire (Join-Path $oldProfile $d); $besoin += Somme $inv["Fichiers $d"] }
        }
        if (Prevu 'Firefox') { $inv['Firefox'] = Get-Inventaire $ffOld; $besoin += Somme $inv['Firefox'] }
        if (Prevu 'AppData') { $inv['AppData'] = Get-Inventaire $adOld $exclAppData; $besoin += Somme $inv['AppData'] }
        if (Prevu 'Axisante') {
            foreach ($a in $axi) {
                $inv["Axisanté $($a.Src)"] = Get-Inventaire $a.Src
                $besoin += Somme $inv["Axisanté $($a.Src)"]
                $besoin += Somme (Get-Inventaire $a.Dst)          # sauvegarde du contenu actuel
            }
        }
        $logiciels = if (Prevu 'Logiciels') { 15GB } else { 0 }  # estimation pour winget
        $marge = 5GB
        $libre = [double](Get-PSDrive C).Free
        $total = $besoin + $logiciels + $marge
        $msg = "nécessaire environ $(Taille $total) (copies $(Taille $besoin)$(if ($logiciels) { ', logiciels ~15 Go' }), marge 5 Go), libre $(Taille $libre)"
        $infos['Espace disque sur C:'] = $msg
        if ($libre -lt $total) {
            if (-not $IgnorerEspace) { throw "Espace insuffisant sur C: : $msg. Libérez de la place, décochez des étapes, ou relancez avec -IgnorerEspace." }
            Noter 'Espace disque' $false "insuffisant mais forcé (-IgnorerEspace) : $msg"
        } else {
            Write-Host "  Espace : $msg" -ForegroundColor Green
        }
    }

    # ------------------------------------------------------------- Logiciels
    if (Prevu 'Logiciels') {
        Debut-Etape 'Logiciels'
        if (-not (Test-Path "$mig\apps.json")) {
            Noter 'Logiciels' $false "pas de liste winget à l'export : réinstaller à partir de la liste du rapport"
        } else {
            winget import -i "$mig\apps.json" --accept-package-agreements --accept-source-agreements --ignore-unavailable
            if ($LASTEXITCODE -eq 0) { Noter 'Logiciels' $true 'réinstallés par winget' }
            else { Noter 'Logiciels' $false "winget n'a pas tout installé : voir la liste des absents dans le rapport" }
        }
        if ($cible.Nom -ne $env:USERNAME) {
            Noter 'Logiciels' $false "installés depuis le compte $env:USERNAME : un logiciel installé « pour l'utilisateur seulement » peut manquer à $($cible.Nom)"
        }
        # Comparaison avec la liste complète de l'ancien poste
        if (Test-Path "$mig\logiciels.csv") {
            $cles = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
                    'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
            if ($cible.Sid) { $cles += "Registry::HKEY_USERS\$($cible.Sid)\Software\Microsoft\Windows\CurrentVersion\Uninstall\*" }
            $installes = @{}
            Get-ItemProperty $cles -ErrorAction SilentlyContinue | Where-Object DisplayName | ForEach-Object { $installes[$_.DisplayName.Trim()] = $true }
            $bruit = 'Update for|Mise à jour|Security Update|Hotfix|KB\d{6,}|Redistributable|Runtime|Language Pack|Module linguistique|Driver|Pilote|WebView2|Microsoft Edge$|Windows SDK|\.NET'
            $script:absents = @(Import-Csv "$mig\logiciels.csv" | Where-Object {
                $_.DisplayName -and -not $installes.ContainsKey($_.DisplayName.Trim()) -and $_.DisplayName -notmatch $bruit
            })
            if ($script:absents.Count) { Noter 'Logiciels' $false "$($script:absents.Count) logiciel(s) de l'ancien poste absent(s) : liste dans le rapport" }
        }
    }

    # ------------------------------------------------------------- Wi-Fi
    if (Prevu 'Wifi') {
        Debut-Etape 'Wifi'
        $nbWifi = 0; $koWifi = 0
        Get-ChildItem "$mig\wifi\*.xml" -ErrorAction SilentlyContinue | ForEach-Object {
            netsh wlan add profile filename="$($_.FullName)" user=all | Out-Null
            if ($LASTEXITCODE -eq 0) { $nbWifi++ } else { $koWifi++ }
        }
        Noter 'Wi-Fi' ($koWifi -eq 0) "$nbWifi profil(s) ajouté(s)$(if ($koWifi) { ", $koWifi en échec" })"
    }

    # ------------------------------------------------------------- Fichiers
    if (Prevu 'Fichiers') {
        Debut-Etape 'Fichiers'
        foreach ($d in $dossiers.Keys) {
            $src = Join-Path $oldProfile $d
            if (-not (Test-Path $src)) { continue }
            # /XC /XN /XO : n'écrase jamais un fichier déjà présent sur le nouveau disque
            robocopy $src $dossiers[$d] /E /XJ /XC /XN /XO /R:1 /W:1 /NP /NDL /LOG+:$log | Out-Null
            if ($LASTEXITCODE -ge 8) { Noter "Fichiers $d" $false "erreurs de copie, voir $log"; continue }
            $v = Verifier-Copie "Fichiers $d" $inv["Fichiers $d"] $dossiers[$d]
            Noter "Fichiers $d" $v.OK "-> $($dossiers[$d]) : $($v.Message)"
        }
    }

    # ------------------------------------------------------------- Firefox
    if (Prevu 'Firefox') {
        Debut-Etape 'Firefox'
        if (-not (Test-Path $ffOld)) {
            Write-Host '  Pas de Firefox sur l''ancien poste.'
        } elseif (Test-Path "$ffNew\profiles.ini") {
            Noter 'Firefox' $false "ignoré : un profil existe déjà. Supprimez $ffNew (Firefox fermé) et relancez."
        } else {
            robocopy $ffOld $ffNew /E /XJ /R:1 /W:1 /NP /NDL /LOG+:$log | Out-Null
            if ($LASTEXITCODE -ge 8) { Noter 'Firefox' $false "erreurs de copie, voir $log" }
            else {
                $v = Verifier-Copie 'Firefox' $inv['Firefox'] $ffNew -Strict
                Noter 'Firefox' $v.OK "mots de passe et favoris : $($v.Message)"
            }
        }
    }

    # ------------------------------------------------------------- Ancien AppData
    # Copié À CÔTÉ (pas fusionné) pour ne pas réimporter les soucis de l'ancien Windows.
    if (Prevu 'AppData') {
        Debut-Etape 'AppData'
        if (Test-Path $adOld) {
            robocopy $adOld $adNew /E /XJ /R:0 /W:0 /NP /NDL /LOG+:$log /XD $exclAppData | Out-Null
            if ($LASTEXITCODE -ge 8) { Noter 'Ancien AppData' $false "erreurs de copie, voir $log" }
            else {
                $v = Verifier-Copie 'Ancien AppData' $inv['AppData'] $adNew $exclAppData -Indicatif
                Noter 'Ancien AppData' $true "-> $adNew : $($v.Message)"
            }
        }
    }

    # ------------------------------------------------------------- Imprimantes et lecteurs réseau
    if (Prevu 'Imprimantes') {
        Debut-Etape 'Imprimantes'
        $virtuelles = '^(Microsoft Print to PDF|Microsoft XPS Document Writer|OneNote|Send To OneNote|Fax)'
        $portsIp = @{}
        if (Test-Path "$mig\ports-imprimantes.csv") { Import-Csv "$mig\ports-imprimantes.csv" | ForEach-Object { $portsIp[$_.Name] = $_.PrinterHostAddress } }
        $existantes = @{}
        Get-Printer -ErrorAction SilentlyContinue | ForEach-Object { $existantes[$_.Name] = $true }
        $imps = if (Test-Path "$mig\imprimantes.csv") { @(Import-Csv "$mig\imprimantes.csv") } else { @() }
        foreach ($p in $imps) {
            if ($p.Name -match $virtuelles -or $p.PortName -match '^(PORTPROMPT:|nul:|SHRFAX:)') { continue }
            if ($existantes.ContainsKey($p.Name)) { Noter "Imprimante $($p.Name)" $true 'déjà présente'; continue }
            if (-not $portsIp.ContainsKey($p.PortName)) {
                Noter "Imprimante $($p.Name)" $false "à installer à la main (port $($p.PortName) : USB, WSD ou imprimante partagée)"
                continue
            }
            try {
                if (-not (Get-PrinterPort -Name $p.PortName -ErrorAction SilentlyContinue)) {
                    Add-PrinterPort -Name $p.PortName -PrinterHostAddress $portsIp[$p.PortName] -ErrorAction Stop
                }
                if (Get-PrinterDriver -Name $p.DriverName -ErrorAction SilentlyContinue) {
                    Add-Printer -Name $p.Name -DriverName $p.DriverName -PortName $p.PortName -ErrorAction Stop
                    Noter "Imprimante $($p.Name)" $true "recréée sur $($portsIp[$p.PortName])"
                } else {
                    Noter "Imprimante $($p.Name)" $false "port $($portsIp[$p.PortName]) prêt ; installer le pilote « $($p.DriverName) » puis relancer l'étape Imprimantes"
                }
            } catch {
                Noter "Imprimante $($p.Name)" $false "échec : $($_.Exception.Message)"
            }
        }
        # Lecteurs réseau : écrits dans la ruche de l'utilisateur (reconnectés à sa prochaine session)
        $lecteurs = if (Test-Path "$mig\lecteurs-reseau.csv") { @(Import-Csv "$mig\lecteurs-reseau.csv" | Where-Object { $_.Lettre -and $_.Chemin }) } else { @() }
        $ruche = if ($cible.Sid) { "Registry::HKEY_USERS\$($cible.Sid)" } else { $null }
        foreach ($l in $lecteurs) {
            if (-not $ruche -or -not (Test-Path $ruche)) { Noter "Lecteur $($l.Lettre):" $false "à reconnecter à la main : $($l.Chemin)"; continue }
            $cle = "$ruche\Network\$($l.Lettre)"
            if (Test-Path $cle) { Noter "Lecteur $($l.Lettre):" $true "déjà présent"; continue }
            try {
                New-Item -Path $cle -Force | Out-Null
                New-ItemProperty -Path $cle -Name RemotePath -Value $l.Chemin -PropertyType String | Out-Null
                New-ItemProperty -Path $cle -Name UserName -Value '' -PropertyType String | Out-Null
                New-ItemProperty -Path $cle -Name ProviderName -Value 'Microsoft Windows Network' -PropertyType String | Out-Null
                New-ItemProperty -Path $cle -Name ProviderType -Value 0x20000 -PropertyType DWord | Out-Null
                New-ItemProperty -Path $cle -Name ConnectionType -Value 1 -PropertyType DWord | Out-Null
                New-ItemProperty -Path $cle -Name DeferFlags -Value 4 -PropertyType DWord | Out-Null
                Noter "Lecteur $($l.Lettre):" $true "$($l.Chemin) (actif à la prochaine ouverture de session, mot de passe possible)"
            } catch {
                Noter "Lecteur $($l.Lettre):" $false "échec ($($_.Exception.Message)) : à reconnecter à la main : $($l.Chemin)"
            }
        }
        if (-not $imps -and -not $lecteurs) { Write-Host '  Rien à restaurer.' }
    }

    # ------------------------------------------------------------- Axisanté
    #   <ancien>\Program Files\AxiSoftware        -> C:\Program Files\AxiSoftware
    #   <ancien>\Program Files (x86)\AxiSoftware  -> C:\Program Files (x86)\AxiSoftware
    #   <ancien>\ProgramData\Axi*                 -> C:\ProgramData\Axi*
    # Les fichiers de l'ancien poste REMPLACENT ceux du nouveau, après sauvegarde vérifiée.
    if (Prevu 'Axisante') {
        Debut-Etape 'Axisante'
        $ouvert = Get-Process -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like 'Axi*' -or ($_.Path -and $_.Path -like '*\AxiSoftware\*') }

        # Versions : le nouveau poste doit avoir la même version installée
        $versionsOk = $true; $ecarts = @()
        if ($axi -and -not @($axi | Where-Object Programme)) {
            # Seulement des données (ProgramData) : impossible de comparer les versions du programme
            $versionsOk = $false; $ecarts += "pas de dossier AxiSoftware dans Program Files sur l'ancien SSD : versions non vérifiables"
        }
        foreach ($a in @($axi | Where-Object Programme)) {
            $vAncien = Get-VersionsExe $a.Src
            $vNouveau = Get-VersionsExe $a.Dst
            $infos["Axisanté $(Split-Path (Split-Path $a.Dst) -Leaf)"] = "ancien : $(Version-Principale $vAncien) ; nouveau : $(if ($vNouveau.Count) { Version-Principale $vNouveau } else { 'non installé' })"
            if (-not $vNouveau.Count) { $versionsOk = $false; $ecarts += "Axisanté n'est pas installé dans $($a.Dst)"; continue }
            $communs = @($vAncien.Keys | Where-Object { $vNouveau.ContainsKey($_) })
            if (-not $communs) { $versionsOk = $false; $ecarts += "aucun programme commun pour comparer les versions dans $($a.Dst)"; continue }
            foreach ($c in $communs) { if ($vAncien[$c] -ne $vNouveau[$c]) { $versionsOk = $false; $ecarts += "$c : ancien $($vAncien[$c]), nouveau $($vNouveau[$c])" } }
        }

        if (-not $axi) {
            Write-Host '  Axisanté non trouvé sur l''ancien SSD : étape ignorée.'
        } elseif ($ouvert) {
            Noter 'Axisanté' $false 'non fait : Axisanté est ouvert. Fermez-le puis relancez l''étape Axisanté.'
        } elseif (-not $versionsOk -and -not $ForcerVersionAxisante) {
            $ecarts | Select-Object -First 5 | ForEach-Object { Write-Host "    $_" -ForegroundColor Yellow }
            Noter 'Axisanté' $false "non fait : versions différentes ou non vérifiables ($(@($ecarts).Count) écart(s), voir ci-dessus). Installez la même version qu'avant, ou relancez avec -ForcerVersionAxisante."
        } else {
            if (-not $versionsOk) { Noter 'Axisanté' $false "versions non conformes, copie forcée : $(($ecarts | Select-Object -First 3) -join ' ; ')" }
            Write-Host '  Dossiers qui vont REMPLACER ceux du nouveau poste :' -ForegroundColor Yellow
            $axi | ForEach-Object { Write-Host "    $($_.Src)  ->  $($_.Dst)" -ForegroundColor Yellow }
            $reponse = if ($Confirme) { 'OUI' } else { Read-Host '  Tapez OUI pour continuer' }
            if ($reponse -cne 'OUI') {
                Noter 'Axisanté' $false 'annulé à la demande'
            } else {
                $services = @(Get-CimInstance Win32_Service | Where-Object {
                    $_.State -eq 'Running' -and ($_.PathName -like '*\AxiSoftware\*' -or $_.Name -like '*Axisant*' -or $_.DisplayName -like '*Axisant*')
                })
                $services | ForEach-Object { Write-Host "  Arrêt du service $($_.Name)"; Stop-Service -Name $_.Name -Force -ErrorAction SilentlyContinue }
                try {
                    # Sauvegarde réservée aux Administrateurs et à SYSTEM (données de santé)
                    $sauvegardeAxi = "C:\Sauvegarde-Axisante-$(Get-Date -Format 'yyyyMMdd-HHmm')"
                    New-Item -ItemType Directory -Force -Path $sauvegardeAxi | Out-Null
                    icacls $sauvegardeAxi /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
                    $sauvegardeOk = ($LASTEXITCODE -eq 0)
                    if (-not $sauvegardeOk) { Write-Host '  Impossible de protéger le dossier de sauvegarde.' -ForegroundColor Red }
                    foreach ($a in $axi) {
                        if (-not $sauvegardeOk -or -not (Test-Path $a.Dst)) { continue }
                        $bk = Join-Path $sauvegardeAxi $a.Dst.Substring(3)
                        $invAvant = Get-Inventaire $a.Dst
                        robocopy $a.Dst $bk /E /XJ /R:1 /W:1 /NP /NDL /LOG+:$log | Out-Null
                        if ($LASTEXITCODE -ge 8) { $sauvegardeOk = $false; continue }
                        $v = Verifier-Copie "Sauvegarde $($a.Dst)" $invAvant $bk -Strict
                        if (-not $v.OK) { $sauvegardeOk = $false }
                    }
                    if (-not $sauvegardeOk) {
                        Noter 'Axisanté' $false "ARRÊTÉ : la sauvegarde protégée du nouveau poste a échoué ou est incomplète (voir $log). Rien n'a été remplacé."
                    } else {
                        foreach ($a in $axi) {
                            # /COPY:DAT : les fichiers prennent les droits du dossier du nouveau poste
                            robocopy $a.Src $a.Dst /E /XJ /COPY:DAT /R:1 /W:1 /NP /NDL /LOG+:$log | Out-Null
                            if ($LASTEXITCODE -ge 8) { Noter "Axisanté $($a.Dst)" $false "erreurs de copie, voir $log"; continue }
                            $v = Verifier-Copie "Axisanté $($a.Dst)" $inv["Axisanté $($a.Src)"] $a.Dst -Strict
                            Noter "Axisanté $($a.Dst)" $v.OK $v.Message
                        }
                        Noter 'Axisanté' $true "ancien contenu du nouveau poste sauvegardé dans $sauvegardeAxi. Vérifiez les derniers dossiers patients."
                    }
                } finally {
                    $services | ForEach-Object { Start-Service -Name $_.Name -ErrorAction SilentlyContinue }
                }
            }
        }
    }

    # ------------------------------------------------------------- Raccourcis
    if (Prevu 'Raccourcis') {
        Debut-Etape 'Raccourcis'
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
} catch {
    $arret = $true
    Noter 'Arrêt' $false $_.Exception.Message
    Write-Host "`nARRÊT : $($_.Exception.Message)" -ForegroundColor Red
}

# =================================================================== RÉCAPITULATIF ET RAPPORT
Write-Host "`n=== RÉCAPITULATIF (Migration SSD $Version) ===" -ForegroundColor Cyan
foreach ($r in $recap) {
    if ($r.OK) { Write-Host ("  OK          {0,-18} {1}" -f $r.Etape, $r.Detail) -ForegroundColor Green }
    else       { Write-Host ("  À REPRENDRE {0,-18} {1}" -f $r.Etape, $r.Detail) -ForegroundColor Yellow }
}

$cheminRapport = $Rapport
if (-not $cheminRapport) {
    $bureau = if ($cible) { Get-DossierUtilisateur 'Desktop' 'Desktop' } else { [Environment]::GetFolderPath('Desktop') }
    $cheminRapport = Join-Path $bureau ("Rapport migration {0}.html" -f $debut.ToString('yyyy-MM-dd HHmm'))
}
if (Ecrire-Rapport $cheminRapport $arret) { Write-Host "`nRapport : $cheminRapport" -ForegroundColor Cyan }
else { $cheminRapport = $null }

$reste = @($recap | Where-Object { -not $_.OK })
$code = if ($arret) { 1 } elseif ($reste) { 2 } else { 0 }

if ($Resultat) {
    # Format texte simple, une information par ligne, champs séparés par des tabulations
    try {
        $net = { param($x) ([string]$x) -replace '[\t\r\n]+', ' ' }
        $lignes = @("Version`t$Version", "Code`t$code", "Rapport`t$(& $net $cheminRapport)",
                    "Migration`t$(if ($mig -and (Test-Path $mig)) { & $net $mig })", "Journal`t$(& $net $log)")
        foreach ($r in $recap) { $lignes += "Etape`t$(if ($r.OK) { 'OK' } else { 'KO' })`t$(& $net $r.Etape)`t$(& $net $r.Detail)" }
        [IO.File]::WriteAllLines($Resultat, [string[]]$lignes, (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

if ($toutFaire -and -not $arret -and $mig -and (Test-Path $mig)) {
    Write-Host "`n$mig contient les mots de passe Wi-Fi (et navigateurs) EN CLAIR." -ForegroundColor Yellow
    $reponse = if ($Confirme -or $reste) { '' } else { Read-Host 'Une fois les CSV Chrome/Edge importés, tapez SUPPRIMER pour effacer ce dossier maintenant (Entrée = plus tard)' }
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
if (-not $arret) { Write-Host "`nTest final : éjectez l'ancien SSD et ouvrez chaque raccourci du Bureau." -ForegroundColor Cyan }
exit $code
