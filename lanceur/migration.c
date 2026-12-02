// Migration SSD : lanceur des scripts PowerShell embarqués.
// Les scripts sont stockés en ressources (RCDATA 101 et 102), extraits dans %TEMP%,
// exécutés avec powershell.exe puis supprimés.
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <stdio.h>
#include <wchar.h>

#define RES_EXPORT   101
#define RES_RESTORE  102

static HANDLE hOut, hIn;

static void say(const wchar_t *fmt, ...) {
    wchar_t buf[2048];
    va_list ap; va_start(ap, fmt);
    _vsnwprintf(buf, 2047, fmt, ap); buf[2047] = 0;
    va_end(ap);
    DWORD n; WriteConsoleW(hOut, buf, (DWORD)wcslen(buf), &n, NULL);
}

static void color(WORD c) { SetConsoleTextAttribute(hOut, c); }

static void readline(wchar_t *buf, DWORD size) {
    DWORD n = 0;
    if (!ReadConsoleW(hIn, buf, size - 1, &n, NULL)) n = 0;
    buf[n] = 0;
    while (n && (buf[n-1] == L'\r' || buf[n-1] == L'\n' || buf[n-1] == L' ')) buf[--n] = 0;
}

static void pause_key(void) {
    wchar_t b[16];
    say(L"\nAppuyez sur Entrée pour continuer...");
    readline(b, 16);
}

// Extrait la ressource dans path (ajoute le BOM UTF-8 si absent : requis par Windows PowerShell 5.1)
static BOOL extract(int id, const wchar_t *path) {
    HRSRC r = FindResourceW(NULL, MAKEINTRESOURCEW(id), (LPCWSTR)RT_RCDATA);
    if (!r) return FALSE;
    HGLOBAL g = LoadResource(NULL, r);
    const unsigned char *data = (const unsigned char *)LockResource(g);
    DWORD size = SizeofResource(NULL, r);
    HANDLE f = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (f == INVALID_HANDLE_VALUE) return FALSE;
    DWORD w;
    BOOL ok = TRUE;
    if (!(size >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF)) {
        static const unsigned char bom[3] = {0xEF, 0xBB, 0xBF};
        ok = WriteFile(f, bom, 3, &w, NULL);
    }
    ok = ok && WriteFile(f, data, size, &w, NULL) && w == size;
    CloseHandle(f);
    return ok;
}

static DWORD run_script(int id, const wchar_t *name, const wchar_t *args) {
    wchar_t dir[MAX_PATH], path[MAX_PATH], ps[MAX_PATH], cmd[4096];
    GetTempPathW(MAX_PATH, dir);
    wcscat(dir, L"MigrationSSD\\");
    CreateDirectoryW(dir, NULL);
    _snwprintf(path, MAX_PATH, L"%s%s", dir, name);

    if (!extract(id, path)) {
        color(FOREGROUND_RED | FOREGROUND_INTENSITY);
        say(L"Impossible d'extraire le script dans %s\n", dir);
        color(FOREGROUND_RED | FOREGROUND_GREEN | FOREGROUND_BLUE);
        return 1;
    }

    GetSystemDirectoryW(ps, MAX_PATH);
    wcscat(ps, L"\\WindowsPowerShell\\v1.0\\powershell.exe");
    _snwprintf(cmd, 4096, L"\"%s\" -NoProfile -ExecutionPolicy Bypass -File \"%s\" %s", ps, path, args ? args : L"");

    STARTUPINFOW si = { sizeof(si) };
    PROCESS_INFORMATION pi;
    DWORD code = 1;
    if (CreateProcessW(NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi)) {
        WaitForSingleObject(pi.hProcess, INFINITE);
        GetExitCodeProcess(pi.hProcess, &code);
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    } else {
        color(FOREGROUND_RED | FOREGROUND_INTENSITY);
        say(L"Impossible de lancer PowerShell (erreur %lu).\n", GetLastError());
        color(FOREGROUND_RED | FOREGROUND_GREEN | FOREGROUND_BLUE);
    }
    DeleteFileW(path);
    RemoveDirectoryW(dir);
    return code;
}

// Demande la lettre de l'ancien SSD (facultatif) et construit "-Source 'F:\'"
static void ask_source(wchar_t *args, size_t size, const wchar_t *extra) {
    wchar_t l[16];
    say(L"Lettre de l'ancien SSD (ex. F), ou Entrée pour détection automatique : ");
    readline(l, 16);
    if (l[0] && iswalpha(l[0]))
        _snwprintf(args, size, L"-Source '%c:\\' %s", towupper(l[0]), extra);
    else
        _snwprintf(args, size, L"%s", extra);
}

int wmain(void) {
    hOut = GetStdHandle(STD_OUTPUT_HANDLE);
    hIn  = GetStdHandle(STD_INPUT_HANDLE);
    SetConsoleTitleW(L"Migration SSD");
    const WORD normal = FOREGROUND_RED | FOREGROUND_GREEN | FOREGROUND_BLUE;

    for (;;) {
        wchar_t choix[16], args[256];
        system("cls");
        color(FOREGROUND_GREEN | FOREGROUND_BLUE | FOREGROUND_INTENSITY);
        say(L"==============================================\n");
        say(L"              MIGRATION SSD\n");
        say(L"==============================================\n\n");
        color(normal);
        say(L"  Sur l'ANCIEN poste (démarré sur l'ancien SSD) :\n");
        say(L"    1. Exporter (logiciels, Wi-Fi, imprimantes...)\n\n");
        say(L"  Sur le NOUVEAU poste (ancien SSD branché en USB) :\n");
        say(L"    2. Restauration complète\n");
        say(L"    3. Axisanté seulement\n");
        say(L"    4. Raccourcis seulement (F:\\ -> C:\\)\n\n");
        say(L"    0. Quitter\n\n");
        say(L"Votre choix : ");
        readline(choix, 16);

        switch (choix[0]) {
        case L'1':
            say(L"\n");
            run_script(RES_EXPORT, L"1-export-ancien.ps1", L"");
            pause_key();
            break;
        case L'2':
            ask_source(args, 256, L"");
            run_script(RES_RESTORE, L"2-restaurer-nouveau.ps1", args);
            pause_key();
            break;
        case L'3':
            color(FOREGROUND_RED | FOREGROUND_GREEN | FOREGROUND_INTENSITY);
            say(L"\nFermez Axisanté avant de continuer.\n");
            color(normal);
            ask_source(args, 256, L"-AxisanteSeulement");
            run_script(RES_RESTORE, L"2-restaurer-nouveau.ps1", args);
            pause_key();
            break;
        case L'4':
            ask_source(args, 256, L"-RaccourcisSeulement");
            run_script(RES_RESTORE, L"2-restaurer-nouveau.ps1", args);
            pause_key();
            break;
        case L'0':
        case L'q': case L'Q':
            return 0;
        default:
            break;
        }
    }
}
