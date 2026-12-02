// Migration SSD : lanceur des scripts PowerShell embarqués.
// Les scripts sont stockés en ressources (RCDATA 101 et 102), extraits dans %TEMP%,
// exécutés avec powershell.exe puis supprimés.
// APP_VERSION est fourni par build.sh à partir du fichier VERSION.
#include <windows.h>
#include <stdio.h>
#include <wchar.h>
#include <wctype.h>

#ifndef APP_VERSION
#define APP_VERSION L"dev"
#endif

#define RES_EXPORT   101
#define RES_RESTORE  102

#define C_NORMAL (FOREGROUND_RED | FOREGROUND_GREEN | FOREGROUND_BLUE)
#define C_TITLE  (FOREGROUND_GREEN | FOREGROUND_BLUE | FOREGROUND_INTENSITY)
#define C_OK     (FOREGROUND_GREEN | FOREGROUND_INTENSITY)
#define C_WARN   (FOREGROUND_RED | FOREGROUND_GREEN | FOREGROUND_INTENSITY)
#define C_ERR    (FOREGROUND_RED | FOREGROUND_INTENSITY)
#define C_STRONG (C_NORMAL | FOREGROUND_INTENSITY)

static HANDLE hOut, hIn;

static void say(const wchar_t *fmt, ...) {
    wchar_t buf[2048];
    va_list ap; va_start(ap, fmt);
    _vsnwprintf(buf, 2047, fmt, ap); buf[2047] = 0;
    va_end(ap);
    DWORD n; WriteConsoleW(hOut, buf, (DWORD)wcslen(buf), &n, NULL);
}

static void color(WORD c) { SetConsoleTextAttribute(hOut, c); }

static void clear_screen(void) {
    CONSOLE_SCREEN_BUFFER_INFO csbi;
    if (!GetConsoleScreenBufferInfo(hOut, &csbi)) return;
    DWORD cells = (DWORD)csbi.dwSize.X * csbi.dwSize.Y, n;
    COORD origin = {0, 0};
    FillConsoleOutputCharacterW(hOut, L' ', cells, origin, &n);
    FillConsoleOutputAttribute(hOut, csbi.wAttributes, cells, origin, &n);
    SetConsoleCursorPosition(hOut, origin);
}

// Lit une ligne. Renvoie FALSE si la console n'est plus lisible (entrée redirigée, fermée).
// Le reste d'une saisie trop longue est jeté pour ne pas déborder sur la question suivante.
static BOOL readline(wchar_t *buf, DWORD size) {
    DWORD n = 0;
    if (!ReadConsoleW(hIn, buf, size - 1, &n, NULL)) { buf[0] = 0; return FALSE; }
    buf[n] = 0;
    BOOL complete = (n > 0 && buf[n-1] == L'\n');
    while (n && (buf[n-1] == L'\r' || buf[n-1] == L'\n' || buf[n-1] == L' ')) buf[--n] = 0;
    if (!complete) {   // ligne plus longue que le tampon : on vide jusqu'au retour à la ligne
        wchar_t junk[64]; DWORD m;
        while (ReadConsoleW(hIn, junk, 63, &m, NULL) && m && junk[m-1] != L'\n') {}
    }
    return TRUE;
}

static void pause_key(void) {
    wchar_t b[16];
    say(L"\nAppuyez sur Entrée pour revenir au menu...");
    readline(b, 16);
}

// ---------------------------------------------------------------- détection
typedef struct {
    wchar_t source;          // lettre de l'ancien SSD (0 si non trouvé)
    BOOL    export_trouve;   // le dossier Migration est présent sur l'ancien SSD
    BOOL    export_local;    // C:\Migration présent : on est sur l'ancien poste, export déjà fait
    BOOL    windows_recent;  // Windows installé il y a moins de 7 jours : probablement le nouveau poste
    BOOL    axisante;        // Axisanté présent sur l'ancien SSD
    wchar_t profil[128];     // nom du profil exporté
} Etat;

static BOOL exists(const wchar_t *p) { return GetFileAttributesW(p) != INVALID_FILE_ATTRIBUTES; }

// Lettre du premier disque D: à Z: qui contient le fichier ou dossier `suffixe`
static wchar_t find_drive(DWORD drives, const wchar_t *suffixe) {
    for (int i = 3; i < 26; i++) {
        if (!(drives & (1u << i))) continue;
        wchar_t p[MAX_PATH];
        _snwprintf(p, MAX_PATH, L"%c:\\%s", L'A' + i, suffixe);
        if (exists(p)) return L'A' + i;
    }
    return 0;
}

static BOOL windows_installe_recemment(void) {
    DWORD date = 0, taille = sizeof(date);
    if (RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion",
                     L"InstallDate", RRF_RT_REG_DWORD, NULL, &date, &taille) != ERROR_SUCCESS || !date)
        return FALSE;
    FILETIME ft; GetSystemTimeAsFileTime(&ft);
    ULONGLONG maintenant = ((((ULONGLONG)ft.dwHighDateTime) << 32) | ft.dwLowDateTime) / 10000000ULL - 11644473600ULL;
    return maintenant >= date && maintenant - date < 7ULL * 24 * 3600;
}

static void detect(Etat *e) {
    ZeroMemory(e, sizeof(*e));
    DWORD old = SetErrorMode(SEM_FAILCRITICALERRORS);   // pas de boîte « insérez un disque »
    DWORD drives = GetLogicalDrives();
    // Même règle que le script 2 : le dossier Migration, sinon un disque avec \Windows et \Users
    e->source = find_drive(drives, L"Migration\\utilisateur.txt");
    e->export_trouve = e->source != 0;
    if (!e->source) {
        wchar_t w = find_drive(drives, L"Windows\\System32");
        if (w) {
            wchar_t p[MAX_PATH];
            _snwprintf(p, MAX_PATH, L"%c:\\Users", w);
            if (exists(p)) e->source = w;
        }
    }
    e->export_local = exists(L"C:\\Migration\\utilisateur.txt");
    e->windows_recent = windows_installe_recemment();
    if (e->source) {
        wchar_t p[MAX_PATH];
        _snwprintf(p, MAX_PATH, L"%c:\\Program Files\\AxiSoftware", e->source);
        e->axisante = exists(p);
        _snwprintf(p, MAX_PATH, L"%c:\\Program Files (x86)\\AxiSoftware", e->source);
        e->axisante = e->axisante || exists(p);
        _snwprintf(p, MAX_PATH, L"%c:\\Migration\\utilisateur.txt", e->source);
        HANDLE f = CreateFileW(p, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
        if (f != INVALID_HANDLE_VALUE) {
            char raw[256]; DWORD r = 0;
            if (ReadFile(f, raw, sizeof(raw) - 1, &r, NULL)) {
                raw[r] = 0;
                char *s = raw;
                if (r >= 3 && (unsigned char)s[0] == 0xEF && (unsigned char)s[1] == 0xBB && (unsigned char)s[2] == 0xBF) s += 3;
                char *end = strpbrk(s, "\r\n"); if (end) *end = 0;
                UINT cp = (s != raw) ? CP_UTF8 : CP_ACP;
                MultiByteToWideChar(cp, 0, s, -1, e->profil, 127);
            }
            CloseHandle(f);
        }
    }
    SetErrorMode(old);
}

// ---------------------------------------------------------------- scripts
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
        color(C_ERR); say(L"Impossible d'extraire le script dans %s\n", dir); color(C_NORMAL);
        return 1;
    }

    GetSystemDirectoryW(ps, MAX_PATH);
    wcscat(ps, L"\\WindowsPowerShell\\v1.0\\powershell.exe");
    _snwprintf(cmd, 4096, L"\"%s\" -NoProfile -ExecutionPolicy Bypass -File \"%s\" %s", ps, path, args ? args : L"");

    STARTUPINFOW si;
    ZeroMemory(&si, sizeof(si));
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi;
    DWORD code = 1;
    if (CreateProcessW(NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi)) {
        WaitForSingleObject(pi.hProcess, INFINITE);
        GetExitCodeProcess(pi.hProcess, &code);
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    } else {
        color(C_ERR); say(L"Impossible de lancer PowerShell (erreur %lu).\n", GetLastError()); color(C_NORMAL);
    }
    DeleteFileW(path);
    RemoveDirectoryW(dir);

    say(L"\n");
    if (code == 0)      { color(C_OK);   say(L"■ Terminé sans erreur.\n"); }
    else if (code == 2) { color(C_WARN); say(L"■ Terminé, avec des points à reprendre : voir le récapitulatif ci-dessus.\n"); }
    else                { color(C_ERR);  say(L"■ Arrêté sur une erreur (code %lu) : lisez le message en rouge ci-dessus.\n", code); }
    color(C_NORMAL);
    return code;
}

// Demande la lettre de l'ancien SSD et construit "-Source 'F:\' <extra>"
static BOOL ask_source(const Etat *e, wchar_t *args, size_t size, const wchar_t *extra) {
    wchar_t l[16];
    if (e->source) say(L"Lettre de l'ancien SSD (Entrée = %c, détecté) : ", e->source);
    else           say(L"Lettre de l'ancien SSD (ex. F) : ");
    if (!readline(l, 16)) return FALSE;
    wchar_t lettre = (l[0] && iswalpha(l[0])) ? towupper(l[0]) : e->source;
    if (lettre) _snwprintf(args, size, L"-Source '%c:\\' %s", lettre, extra);
    else        _snwprintf(args, size, L"%s", extra);
    return TRUE;
}

static BOOL confirm(const wchar_t *question) {
    wchar_t r[16];
    say(L"%s (o/N) : ", question);
    if (!readline(r, 16)) return FALSE;
    return r[0] == L'o' || r[0] == L'O';
}

static void item(const wchar_t *txt, BOOL conseille) {
    if (conseille) { color(C_STRONG); say(L"    %s", txt); color(C_OK); say(L"   ← conseillé\n"); color(C_NORMAL); }
    else say(L"    %s\n", txt);
}

int wmain(void) {
    hOut = GetStdHandle(STD_OUTPUT_HANDLE);
    hIn  = GetStdHandle(STD_INPUT_HANDLE);
    SetConsoleTitleW(L"Migration SSD " APP_VERSION);

    for (;;) {
        wchar_t choix[16], args[256], libelle[96];
        Etat e; detect(&e);
        BOOL ancien_ssd_branche = e.source != 0;
        BOOL nouveau_probable = ancien_ssd_branche || e.windows_recent;

        clear_screen();
        color(C_TITLE);
        say(L"==============================================\n");
        say(L"   MIGRATION SSD   version %s\n", APP_VERSION);
        say(L"==============================================\n");
        color(C_NORMAL);
        if (ancien_ssd_branche) {
            say(L"Poste détecté : "); color(C_OK); say(L"NOUVEAU poste\n"); color(C_NORMAL);
            say(L"Ancien SSD    : "); color(C_OK); say(L"%c:\\", e.source); color(C_NORMAL);
            if (e.profil[0]) say(L"   profil « %s »", e.profil);
            say(L"%s\n", e.axisante ? L"   Axisanté trouvé" : L"   pas d'Axisanté");
            if (!e.export_trouve) {
                color(C_WARN); say(L"  Pas de dossier Migration sur ce disque : seules les options 3 et 4 sont utilisables.\n"); color(C_NORMAL);
            }
        } else if (e.export_local) {
            say(L"Poste détecté : "); color(C_OK); say(L"ANCIEN poste"); color(C_NORMAL);
            say(L" (export déjà fait dans C:\\Migration)\n");
        } else if (e.windows_recent) {
            say(L"Poste détecté : "); color(C_WARN); say(L"probablement le NOUVEAU poste"); color(C_NORMAL);
            say(L" (Windows installé il y a moins de 7 jours)\n");
            say(L"  Branchez l'ancien SSD en USB puis appuyez sur Entrée pour relancer la détection.\n");
        } else {
            say(L"Poste détecté : "); color(C_OK); say(L"ANCIEN poste probable"); color(C_NORMAL);
            say(L" (aucun export ni ancien SSD trouvé)\n");
        }

        say(L"\n  Sur l'ANCIEN poste (démarré sur l'ancien SSD) :\n");
        item(L"1. Exporter (logiciels, Wi-Fi, imprimantes...)", !nouveau_probable && !e.export_local);
        say(L"\n  Sur le NOUVEAU poste (ancien SSD branché en USB) :\n");
        item(L"2. Restauration complète", ancien_ssd_branche && e.export_trouve);
        item(L"3. Axisanté seulement", FALSE);
        if (ancien_ssd_branche) _snwprintf(libelle, 96, L"4. Raccourcis seulement (%c:\\ -> C:\\)", e.source);
        else         _snwprintf(libelle, 96, L"4. Raccourcis seulement (ancien SSD -> C:\\)");
        item(libelle, FALSE);
        say(L"\n    0. Quitter\n\nVotre choix : ");
        if (!readline(choix, 16)) return 1;   // console illisible : on quitte au lieu de boucler

        switch (choix[0]) {
        case L'1':
            if (nouveau_probable && !confirm(L"\nCe poste semble être le NOUVEAU. Exporter quand même ?")) break;
            say(L"\n");
            run_script(RES_EXPORT, L"1-export-ancien.ps1", L"");
            pause_key();
            break;
        case L'2':
            if (!ask_source(&e, args, 256, L"")) return 1;
            run_script(RES_RESTORE, L"2-restaurer-nouveau.ps1", args);
            pause_key();
            break;
        case L'3':
            color(C_WARN); say(L"\nFermez Axisanté avant de continuer.\n"); color(C_NORMAL);
            if (!ask_source(&e, args, 256, L"-AxisanteSeulement")) return 1;
            run_script(RES_RESTORE, L"2-restaurer-nouveau.ps1", args);
            pause_key();
            break;
        case L'4':
            if (!ask_source(&e, args, 256, L"-RaccourcisSeulement")) return 1;
            run_script(RES_RESTORE, L"2-restaurer-nouveau.ps1", args);
            pause_key();
            break;
        case L'0':
        case L'q': case L'Q':
            return 0;
        default:
            break;   // Entrée seule : on relance la détection
        }
    }
}
