#!/bin/sh
# Compile dist/MigrationSSD.exe (console, C, MinGW : paquet gcc-mingw-w64-x86-64)
# et dist/MigrationSSD-Assistant.exe (fenêtre, C# WinForms .NET Framework 4, Mono : paquets mono-mcs et libmono-system-windows-forms4.0-cil).
# La version vient du fichier VERSION ; les scripts doivent porter la même.
set -e
cd "$(dirname "$0")"
V=$(tr -d ' \r\n' < VERSION)
echo "$V" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "VERSION invalide : $V" >&2; exit 1; }
for f in scripts/*.ps1; do
  grep -q "^\$Version = '$V'" "$f" || { echo "$f ne porte pas la version $V" >&2; exit 1; }
  # Windows PowerShell 5.1 a besoin du BOM UTF-8 pour lire les accents
  [ "$(head -c 3 "$f" | od -An -tx1 | tr -d ' ')" = "efbbbf" ] || { echo "$f : BOM UTF-8 manquant" >&2; exit 1; }
done
mkdir -p dist
rm -f dist/MigrationSSD.exe.sha256

# --- Lanceur console
printf '#define VER_COMMA %s,0\n#define VER_STR "%s"\n' "$(echo "$V" | tr . ,)" "$V" > dist/version.h
x86_64-w64-mingw32-windres -I dist -I lanceur lanceur/res.rc -O coff -o dist/res.o
x86_64-w64-mingw32-gcc -municode -O2 -s -static -Wall -Wextra "-DAPP_VERSION=L\"$V\"" \
  lanceur/migration.c dist/res.o -ladvapi32 -o dist/MigrationSSD.exe
rm dist/res.o
# Ressources Windows de l'assistant (manifeste administrateur + version) : mcs ignore -win32manifest
x86_64-w64-mingw32-windres -I dist -I assistant assistant/res.rc -O res -o dist/assistant.res
rm dist/version.h

# --- Assistant fenêtré
cat > dist/Version.cs <<EOF
[assembly: System.Reflection.AssemblyVersion("$V.0")]
[assembly: System.Reflection.AssemblyFileVersion("$V.0")]
[assembly: System.Reflection.AssemblyProduct("Migration SSD")]
[assembly: System.Reflection.AssemblyTitle("Migration SSD - assistant")]
namespace MigrationSSD { static class VersionInfo { public const string Numero = "$V"; } }
EOF
mcs -nologo -codepage:utf8 -target:winexe -optimize+ -platform:anycpu \
  -r:System.Windows.Forms.dll -r:System.Drawing.dll \
  -win32res:dist/assistant.res \
  -resource:scripts/1-export-ancien.ps1,1-export-ancien.ps1 \
  -resource:scripts/2-restaurer-nouveau.ps1,2-restaurer-nouveau.ps1 \
  -out:dist/MigrationSSD-Assistant.exe assistant/Assistant.cs dist/Version.cs
rm dist/Version.cs dist/assistant.res

cd dist && sha256sum MigrationSSD.exe MigrationSSD-Assistant.exe | tee SHA256SUMS.txt
