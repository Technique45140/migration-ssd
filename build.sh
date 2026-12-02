#!/bin/sh
# Compile dist/MigrationSSD.exe (MinGW : paquet gcc-mingw-w64-x86-64).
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
printf '#define VER_COMMA %s,0\n#define VER_STR "%s"\n' "$(echo "$V" | tr . ,)" "$V" > dist/version.h
x86_64-w64-mingw32-windres -I dist -I lanceur lanceur/res.rc -O coff -o dist/res.o
x86_64-w64-mingw32-gcc -municode -O2 -s -static -Wall -Wextra "-DAPP_VERSION=L\"$V\"" \
  lanceur/migration.c dist/res.o -ladvapi32 -o dist/MigrationSSD.exe
rm dist/res.o dist/version.h
cd dist && sha256sum MigrationSSD.exe | tee MigrationSSD.exe.sha256
