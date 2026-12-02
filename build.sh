#!/bin/sh
# Compile dist/MigrationSSD.exe (MinGW : paquet gcc-mingw-w64-x86-64)
set -e
cd "$(dirname "$0")"
mkdir -p dist
x86_64-w64-mingw32-windres lanceur/res.rc -O coff -o dist/res.o
x86_64-w64-mingw32-gcc -municode -O2 -s -static -Wall lanceur/migration.c dist/res.o -o dist/MigrationSSD.exe
rm dist/res.o
sha256sum dist/MigrationSSD.exe
