// Migration SSD : assistant fenêtré (WinForms, .NET Framework 4).
// Les scripts PowerShell sont embarqués en ressources, extraits dans %TEMP% puis lancés
// en mode sans questions (-Confirme) : les confirmations se font dans la fenêtre.
// La version (VersionInfo.Numero) est générée par build.sh à partir du fichier VERSION.
//
// Écran (maquette « C · une seule action conseillée ») : un bandeau dit si ce PC est l'ancien
// ou le nouveau poste, avec les raisons ; un seul gros bouton fait l'action conseillée ; un
// encadré en bas permet de basculer si la détection se trompe. Après l'export, un écran
// « Avant d'éteindre ce PC » reprend la clé BitLocker et les gestes à faire à la main.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Microsoft.Win32;

namespace MigrationSSD
{
    static class Programme
    {
        [STAThread]
        static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new Fenetre());
        }
    }

    // Ce que l'on sait du poste et de l'ancien SSD (mêmes règles que le script 2 et le lanceur console)
    class Etat
    {
        public char Source;            // lettre de l'ancien SSD, '\0' si absent
        public bool ExportTrouve;      // dossier Migration présent sur l'ancien SSD
        public bool ExportLocal;       // C:\Migration présent : ancien poste, export déjà fait
        public DateTime? DateExport;   // date de l'export trouvé (ancien SSD ou C:\Migration)
        public DateTime? InstallWindows;
        public bool Axisante;          // Axisanté présent sur l'ancien SSD
        public bool AxisanteLocal;     // Axisanté installé sur ce PC
        public string Profil = "";

        public bool WindowsRecent { get { return InstallWindows.HasValue && (DateTime.Now - InstallWindows.Value).TotalDays < 7; } }

        public static Etat Detecter(char forcee)
        {
            var e = new Etat();
            var lettres = DriveInfo.GetDrives().Where(d => d.IsReady && d.Name[0] != 'C')
                                   .Select(d => d.Name[0]).ToList();
            if (forcee != '\0')
            {
                // Disque choisi dans la liste : on le prend tel quel, même sans export
                e.Source = forcee;
                e.ExportTrouve = File.Exists(forcee + @":\Migration\utilisateur.txt");
            }
            if (e.Source == '\0')
                foreach (char l in lettres)
                    if (File.Exists(l + @":\Migration\utilisateur.txt")) { e.Source = l; e.ExportTrouve = true; break; }
            if (e.Source == '\0')
                foreach (char l in lettres)
                    if (Directory.Exists(l + @":\Windows\System32") && Directory.Exists(l + @":\Users")) { e.Source = l; break; }
            e.ExportLocal = File.Exists(@"C:\Migration\utilisateur.txt");
            e.InstallWindows = DateInstallation();
            e.AxisanteLocal = AxiSoftware(@"C:\");
            if (e.ExportLocal) e.DateExport = DateFichier(@"C:\Migration\utilisateur.txt");
            if (e.Source != '\0')
            {
                string r = e.Source + @":\";
                e.Axisante = AxiSoftware(r);
                if (e.ExportTrouve) e.DateExport = DateFichier(r + @"Migration\utilisateur.txt");
                try { if (e.ExportTrouve) e.Profil = File.ReadAllLines(r + @"Migration\utilisateur.txt", Encoding.Default).FirstOrDefault() ?? ""; }
                catch { }
                e.Profil = e.Profil.Trim().TrimStart(new[] { '\uFEFF' });
            }
            return e;
        }

        static bool AxiSoftware(string racine)
        {
            return Directory.Exists(racine + @"Program Files\AxiSoftware") || Directory.Exists(racine + @"Program Files (x86)\AxiSoftware");
        }

        static DateTime? DateFichier(string chemin)
        {
            try { return File.GetLastWriteTime(chemin); } catch { return null; }
        }

        static DateTime? DateInstallation()
        {
            try
            {
                using (var k = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64)
                                          .OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion"))
                {
                    object v = k == null ? null : k.GetValue("InstallDate");
                    if (v == null) return null;
                    return new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(Convert.ToInt64(v)).ToLocalTime();
                }
            }
            catch { return null; }
        }
    }

    // ====================================================================== contrôles dessinés
    static class Dessin
    {
        public static GraphicsPath Arrondi(RectangleF r, float rayon)
        {
            var p = new GraphicsPath();
            float d = Math.Min(rayon * 2, Math.Min(r.Width, r.Height));
            if (d <= 0) { p.AddRectangle(r); return p; }
            p.AddArc(r.X, r.Y, d, d, 180, 90);
            p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }

        public static Image Logo()
        {
            try
            {
                using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("logo.png"))
                    return s == null ? null : new Bitmap(s);
            }
            catch { return null; }
        }
    }

    enum StylePilule { Clair, Voile, Pointille }

    class Pilule
    {
        public string Texte; public StylePilule Style;
        public Pilule(string t, StylePilule s) { Texte = t; Style = s; }
    }

    // Bandeau coloré : chemin des données, « Ce PC est le / Nouveau poste », raisons, logo à droite
    class Bandeau : Control
    {
        public Color Accent = Color.FromArgb(29, 95, 209);
        public List<Pilule> Pilules = new List<Pilule>();
        public string SousTitre = "", Titre = "";
        public List<string> Raisons = new List<string>();
        public bool Coche;
        public Image Logo;
        readonly Font fPilule, fSous, fTitre, fRaison;
        float k = 1f;

        public Bandeau(Font baseFont)
        {
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            var fam = baseFont.FontFamily;
            fPilule = new Font(fam, 9.5f, FontStyle.Bold);
            fSous = new Font(fam, 10f);
            fTitre = new Font(fam, 24f, FontStyle.Bold);
            fRaison = new Font(fam, 9f);
            using (var g = CreateGraphics()) k = g.DpiX / 96f;
        }

        public void Maj() { Height = Mesurer(); Invalidate(); }

        protected override void OnSizeChanged(EventArgs e)
        {
            base.OnSizeChanged(e);
            int h = Mesurer();
            if (h != Height) Height = h;
        }

        float LargeurLogo { get { return Logo == null || Width < 640 * k ? 0 : HauteurLogo * Logo.Width / Logo.Height; } }
        float HauteurLogo { get { return 120 * k; } }
        float Gauche { get { return 40 * k; } }
        float LargeurTexte { get { return Math.Max(200 * k, Width - Gauche * 2 - (LargeurLogo > 0 ? LargeurLogo + 24 * k : 0)); } }

        int Mesurer() { return (int)Math.Ceiling(Disposer(null)); }

        // Dessine (g non nul) ou mesure (g nul) ; renvoie la hauteur totale
        float Disposer(Graphics g)
        {
            float x0 = Gauche, y = 28 * k, larg = LargeurTexte;
            // 1. Chemin des données
            if (Pilules.Count > 0)
            {
                float x = x0, hp = TextRenderer.MeasureText("Ag", fPilule).Height + 10 * k;
                for (int i = 0; i < Pilules.Count; i++)
                {
                    var p = Pilules[i];
                    float lp = TextRenderer.MeasureText(p.Texte, fPilule).Width + 20 * k;
                    if (i > 0)
                    {
                        float la = 34 * k;
                        if (x + la + lp > x0 + larg) { x = x0; y += hp + 8 * k; }
                        else
                        {
                            if (g != null) Fleche(g, x, y + hp / 2, la, p.Style == StylePilule.Pointille);
                            x += la + 10 * k;
                        }
                    }
                    if (g != null) DessinerPilule(g, p, new RectangleF(x, y, lp, hp));
                    x += lp + 10 * k;
                }
                y += hp + 18 * k;
            }
            // 2. Titre (avec coche ronde éventuelle)
            float xt = x0;
            int hs = TextRenderer.MeasureText("Ag", fSous).Height, ht = TextRenderer.MeasureText("Ag", fTitre).Height;
            if (Coche)
            {
                float d = 48 * k;
                if (g != null)
                {
                    g.FillEllipse(Brushes.White, x0, y + (hs + ht - d) / 2, d, d);
                    using (var pen = new Pen(Accent, 4 * k) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round })
                    {
                        float cx = x0, cy = y + (hs + ht - d) / 2;
                        g.DrawLines(pen, new[] { new PointF(cx + d * .28f, cy + d * .52f), new PointF(cx + d * .44f, cy + d * .68f), new PointF(cx + d * .74f, cy + d * .34f) });
                    }
                }
                xt += d + 16 * k;
            }
            if (g != null)
            {
                TextRenderer.DrawText(g, SousTitre, fSous, new Point((int)xt, (int)y), Color.White, TextFormatFlags.NoPadding);
                TextRenderer.DrawText(g, Titre, fTitre, new Rectangle((int)xt, (int)(y + hs), (int)(x0 + larg - xt), ht), Color.White, TextFormatFlags.NoPadding | TextFormatFlags.EndEllipsis);
            }
            y += hs + ht + 14 * k;
            // 3. Raisons de la détection
            if (Raisons.Count > 0)
            {
                float x = x0, hr = TextRenderer.MeasureText("Ag", fRaison).Height + 10 * k;
                foreach (var r in Raisons)
                {
                    float lr = TextRenderer.MeasureText(r, fRaison).Width + 18 * k;
                    if (x > x0 && x + lr > x0 + larg) { x = x0; y += hr + 8 * k; }
                    if (g != null)
                    {
                        var rect = new RectangleF(x, y, lr, hr);
                        using (var chemin = Dessin.Arrondi(rect, 6 * k))
                        using (var pen = new Pen(Color.FromArgb(150, Color.White), 1))
                            g.DrawPath(pen, chemin);
                        TextRenderer.DrawText(g, r, fRaison, Rectangle.Round(rect), Color.White, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding);
                    }
                    x += lr + 8 * k;
                }
                y += hr;
            }
            y += 28 * k;
            return Math.Max(y, LargeurLogo > 0 ? HauteurLogo + 56 * k : 0);
        }

        void DessinerPilule(Graphics g, Pilule p, RectangleF r)
        {
            Color texte = Color.White;
            using (var chemin = Dessin.Arrondi(r, r.Height / 2))
            {
                if (p.Style == StylePilule.Clair) { g.FillPath(Brushes.White, chemin); texte = Accent; }
                else if (p.Style == StylePilule.Voile) using (var b = new SolidBrush(Color.FromArgb(46, Color.White))) g.FillPath(b, chemin);
                else using (var pen = new Pen(Color.FromArgb(180, Color.White), 1) { DashStyle = DashStyle.Dash }) g.DrawPath(pen, chemin);
            }
            TextRenderer.DrawText(g, p.Texte, fPilule, Rectangle.Round(r), texte, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding);
        }

        void Fleche(Graphics g, float x, float y, float l, bool pointillee)
        {
            using (var pen = new Pen(pointillee ? Color.FromArgb(160, Color.White) : Color.White, 2 * k))
            {
                if (pointillee) pen.DashStyle = DashStyle.Dash;
                g.DrawLine(pen, x, y, x + l - 2 * k, y);
                pen.DashStyle = DashStyle.Solid;
                g.DrawLines(pen, new[] { new PointF(x + l - 7 * k, y - 5 * k), new PointF(x + l - 2 * k, y), new PointF(x + l - 7 * k, y + 5 * k) });
            }
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            var zone = ClientRectangle;
            if (zone.Width <= 0 || zone.Height <= 0) return;
            // Dégradé : couleur pleine jusqu'à 46 % puis vers le blanc, où se pose le logo
            using (var b = new LinearGradientBrush(zone, Accent, Color.White, LinearGradientMode.Horizontal))
            {
                if (LargeurLogo > 0)
                    b.InterpolationColors = new ColorBlend { Colors = new[] { Accent, Accent, Color.White }, Positions = new[] { 0f, 0.46f, 1f } };
                else
                    b.InterpolationColors = new ColorBlend { Colors = new[] { Accent, Accent }, Positions = new[] { 0f, 1f } };
                g.FillRectangle(b, zone);
            }
            Disposer(g);
            if (LargeurLogo > 0)
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.DrawImage(Logo, Width - Gauche - LargeurLogo, (Height - HauteurLogo) / 2, LargeurLogo, HauteurLogo);
            }
        }
    }

    // Bouton arrondi : plein (action principale) ou contour (action secondaire)
    class BoutonRond : Button
    {
        public Color Couleur = Color.FromArgb(29, 95, 209);
        public bool Contour;
        public int Rayon = 8;

        public BoutonRond()
        {
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint, true);
            FlatStyle = FlatStyle.Flat;
            Cursor = Cursors.Hand;
        }

        public override Size GetPreferredSize(Size proposedSize)
        {
            var t = TextRenderer.MeasureText(Text, Font);
            return new Size(t.Width + Padding.Horizontal, t.Height + Padding.Vertical);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Parent != null ? Parent.BackColor : Color.White);
            float k = g.DpiX / 96f;
            var r = new RectangleF(1, 1, Width - 3, Height - 3);
            Color fond = Enabled ? Couleur : Color.FromArgb(214, 219, 226);
            Color texte = Enabled ? Color.White : Color.FromArgb(95, 104, 116);
            using (var chemin = Dessin.Arrondi(r, Rayon * k))
            {
                if (Contour)
                {
                    g.FillPath(Brushes.White, chemin);
                    using (var pen = new Pen(Enabled ? Couleur : Color.FromArgb(185, 194, 205), 1.5f * k)) g.DrawPath(pen, chemin);
                    texte = Enabled ? Couleur : Color.FromArgb(125, 134, 146);
                }
                else g.FillPath(new SolidBrush(fond), chemin);
            }
            TextRenderer.DrawText(g, Text, Font, ClientRectangle, texte, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.WordBreak);
            if (Focused && ShowFocusCues)
                using (var pen = new Pen(Contour ? Couleur : Color.White) { DashStyle = DashStyle.Dot })
                    g.DrawRectangle(pen, 4 * k, 4 * k, Width - 9 * k, Height - 9 * k);
        }
    }

    // Étiquette sur fond arrondi (« Logiciels », « Wi-Fi »…)
    class Puce : Label
    {
        public Color Fond = Color.FromArgb(238, 242, 247);
        public Puce(string texte, Color fond)
        {
            Text = texte; Fond = fond; AutoSize = true;
            Padding = new Padding(8, 4, 8, 4); Margin = new Padding(0, 2, 6, 4);
            ForeColor = Color.FromArgb(27, 36, 48);
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            e.Graphics.Clear(Parent != null ? Parent.BackColor : Color.White);
            using (var chemin = Dessin.Arrondi(new RectangleF(0, 0, Width - 1, Height - 1), 6 * e.Graphics.DpiX / 96f))
            using (var b = new SolidBrush(Fond)) e.Graphics.FillPath(b, chemin);
            TextRenderer.DrawText(e.Graphics, Text, Font, ClientRectangle, ForeColor, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }
    }

    // Panneau à bord arrondi : encadré pointillé du bas, cartes numérotées de fin d'export
    class Cadre : Panel
    {
        public Color Bord = Color.FromArgb(185, 194, 205);
        public float Epaisseur = 1;
        public bool Pointille;
        public int Numero;               // 0 = pas de pastille numérotée
        public Color CouleurNumero = Color.FromArgb(233, 237, 242), TexteNumero = Color.FromArgb(61, 70, 82);

        public Cadre()
        {
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            BackColor = Color.White;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(BackColor);
            float k = g.DpiX / 96f, m = Epaisseur * k / 2 + 1;
            using (var chemin = Dessin.Arrondi(new RectangleF(m, m, Width - 2 * m - 1, Height - 2 * m - 1), 10 * k))
            using (var pen = new Pen(Bord, Epaisseur * k))
            {
                if (Pointille) pen.DashStyle = DashStyle.Dash;
                g.DrawPath(pen, chemin);
            }
            if (Numero > 0)
            {
                float d = 28 * k;
                var r = new RectangleF(18 * k, 16 * k, d, d);
                using (var b = new SolidBrush(CouleurNumero)) g.FillEllipse(b, r);
                using (var f = new Font(Font, FontStyle.Bold))
                    TextRenderer.DrawText(g, Numero.ToString(), f, Rectangle.Round(r), TexteNumero, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding);
            }
        }
    }

    // ====================================================================== fenêtre
    class Fenetre : Form
    {
        static readonly Color Bleu = Color.FromArgb(29, 95, 209), Rouge = Color.FromArgb(168, 46, 46),
                              RougeBouton = Color.FromArgb(206, 72, 72), Vert = Color.FromArgb(31, 122, 69),
                              Ocre = Color.FromArgb(162, 75, 8), Brique = Color.FromArgb(185, 45, 30),
                              Encre = Color.FromArgb(27, 36, 48), Gris = Color.FromArgb(79, 89, 102),
                              FondPuceBleu = Color.FromArgb(238, 242, 247), FondPuceRouge = Color.FromArgb(247, 238, 230);

        // Étapes du script 2 : nom technique, libellé, besoin du dossier Migration, libellé court
        static readonly string[,] Etapes = {
            { "Logiciels",   "Logiciels (winget)",            "1", "Logiciels" },
            { "Wifi",        "Profils Wi-Fi",                 "1", "Wi-Fi" },
            { "Fichiers",    "Bureau, Documents, Images…",    "0", "Fichiers" },
            { "Firefox",     "Firefox (mots de passe)",       "0", "Firefox" },
            { "AppData",     "Ancien AppData (à côté)",       "0", "AppData" },
            { "Imprimantes", "Imprimantes, lecteurs réseau",  "1", "Imprimantes" },
            { "Axisante",    "Axisanté (remplace)",           "0", "Axisanté" },
            { "Raccourcis",  "Raccourcis vers C:\\",          "0", "Raccourcis" },
        };

        Bandeau bandeau;
        TableLayoutPanel pageAccueil, pageFin, finContenu;
        Panel pied;
        Label lblDescription, lblNote, lblPied, lblEtape, lblResultat, lblInclus;
        FlowLayoutPanel lignePuces, ligneRes;
        LinkLabel lienPerso, lienDetail;
        Panel options, zoneProg;
        ComboBox cmbSource;
        BoutonRond btnPrincipal, btnBascule;
        Button btnActualiser, btnRapport, btnJournal, btnSupprimer;
        readonly List<CheckBox> cases = new List<CheckBox>();
        ProgressBar barre;
        TextBox journal;
        Image logo;

        Etat etat;
        bool? modeForce;                 // null = selon la détection ; true = nouveau poste ; false = ancien
        bool modeNouveau;
        Process processus;
        string rapport, dossierMigration, fichierResultat, dossierTemp, journalCopies;
        char sourcePrecedente = '\0';
        // Dernière exécution, pour la relancer avec -IgnorerEspace si l'espace manque
        string dernierScript, derniersArgs; int dernierNbEtapes;
        bool derniereRestaurationComplete;   // Logiciels, Wi-Fi et Imprimantes faits : le dossier Migration a servi

        public Fenetre()
        {
            Text = "Migration SSD " + VersionInfo.Numero;
            Font = new Font("Segoe UI", 9.5f);
            AutoScaleMode = AutoScaleMode.Dpi;
            MinimumSize = new Size(760, 660);
            Size = new Size(1000, 760);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.White;
            ForeColor = Encre;
            logo = Dessin.Logo();
            try
            {
                using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("icone.ico"))
                    if (s != null) Icon = new Icon(s);   // toutes les tailles : barre des tâches nette
            }
            catch { }
            Construire();
            Shown += (s, e) => Actualiser('\0');
            FormClosing += Fermeture;
        }

        Label Texte(string t, float taille = 0, FontStyle style = FontStyle.Regular, Color? couleur = null)
        {
            return new Label
            {
                Text = t, AutoSize = true, Dock = DockStyle.Fill,
                Font = taille > 0 || style != FontStyle.Regular ? new Font(Font.FontFamily, taille > 0 ? taille : Font.Size, style) : Font,
                ForeColor = couleur ?? Encre, Margin = new Padding(0, 0, 0, 10),
            };
        }

        void Construire()
        {
            var racine = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 4, BackColor = Color.White, Margin = Padding.Empty };
            racine.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            racine.RowStyles.Add(new RowStyle(SizeType.AutoSize));       // bandeau
            racine.RowStyles.Add(new RowStyle(SizeType.Percent, 100));   // accueil
            racine.RowStyles.Add(new RowStyle(SizeType.Percent, 0));     // fin d'export (à la place de l'accueil)
            racine.RowStyles.Add(new RowStyle(SizeType.AutoSize));       // encadré du bas
            Controls.Add(racine);

            bandeau = new Bandeau(Font) { Logo = logo, Anchor = AnchorStyles.Left | AnchorStyles.Right | AnchorStyles.Top, Margin = Padding.Empty };
            racine.Controls.Add(bandeau, 0, 0);

            ConstruireAccueil();
            racine.Controls.Add(pageAccueil, 0, 1);
            ConstruireFin();
            racine.Controls.Add(pageFin, 0, 2);

            // Encadré « Ce n'est pas le bon PC ? »
            pied = new Panel { Dock = DockStyle.Fill, AutoSize = true, Padding = new Padding(40, 4, 40, 20), Margin = Padding.Empty };
            var cadre = new Cadre { Pointille = true, Dock = DockStyle.Top, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Padding = new Padding(16, 10, 12, 10) };
            var lignePied = new TableLayoutPanel { Dock = DockStyle.Top, AutoSize = true, ColumnCount = 2, BackColor = Color.White };
            lignePied.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            lignePied.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            lblPied = new Label { AutoSize = true, Anchor = AnchorStyles.Left | AnchorStyles.Right, ForeColor = Color.FromArgb(61, 70, 82), Margin = new Padding(0, 0, 12, 0) };
            btnBascule = new BoutonRond { Contour = true, AutoSize = true, Padding = new Padding(16, 8, 16, 8), Font = new Font(Font, FontStyle.Bold), Anchor = AnchorStyles.Right };
            btnBascule.Click += (s, e) => { modeForce = !modeNouveau; Afficher(); };
            lignePied.Controls.Add(lblPied, 0, 0); lignePied.Controls.Add(btnBascule, 1, 0);
            cadre.Controls.Add(lignePied);
            pied.Controls.Add(cadre);
            racine.Controls.Add(pied, 0, 3);
        }

        void ConstruireAccueil()
        {
            pageAccueil = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, Padding = new Padding(40, 24, 40, 8), BackColor = Color.White, Margin = Padding.Empty };
            pageAccueil.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            for (int i = 0; i < 6; i++) pageAccueil.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            pageAccueil.RowStyles.Add(new RowStyle(SizeType.Percent, 100));   // journal
            pageAccueil.RowStyles.Add(new RowStyle(SizeType.AutoSize));       // résultat

            btnPrincipal = new BoutonRond { AutoSize = true, Padding = new Padding(36, 14, 36, 14), Rayon = 10, Font = new Font(Font.FontFamily, 12.5f, FontStyle.Bold), Anchor = AnchorStyles.Left, Margin = new Padding(0, 0, 0, 14) };
            btnPrincipal.Click += (s, e) => ActionPrincipale();
            pageAccueil.Controls.Add(btnPrincipal, 0, 0);

            lblDescription = Texte("", 0, FontStyle.Regular, Gris);
            pageAccueil.Controls.Add(lblDescription, 0, 1);

            // « Inclus : Logiciels, Wi-Fi… Personnaliser »
            lignePuces = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, WrapContents = true, Margin = new Padding(0, 0, 0, 10) };
            lblInclus = new Label { AutoSize = true, Font = new Font(Font.FontFamily, 9f, FontStyle.Bold), ForeColor = Color.FromArgb(61, 70, 82), Margin = new Padding(0, 6, 6, 0) };
            lienPerso = new LinkLabel { Text = "Personnaliser", AutoSize = true, Margin = new Padding(4, 6, 0, 0), LinkColor = Bleu, ActiveLinkColor = Color.FromArgb(18, 63, 143) };
            lienPerso.LinkClicked += (s, e) => { options.Visible = !options.Visible; lienPerso.Text = options.Visible ? "Masquer les options" : "Personnaliser"; };
            pageAccueil.Controls.Add(lignePuces, 0, 2);

            // Note d'information (ancien poste)
            lblNote = new Label { AutoSize = true, Dock = DockStyle.Fill, BackColor = Color.FromArgb(243, 246, 250), ForeColor = Color.FromArgb(61, 70, 82), Padding = new Padding(12, 10, 12, 10), Margin = new Padding(0, 0, 0, 10) };
            pageAccueil.Controls.Add(lblNote, 0, 3);

            // Options : ancien SSD et étapes une à une
            options = new Panel { AutoSize = true, Dock = DockStyle.Fill, Visible = false, Margin = new Padding(0, 0, 0, 10) };
            var grilleOpt = new TableLayoutPanel { Dock = DockStyle.Top, AutoSize = true, ColumnCount = 1 };
            var ligneSource = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, WrapContents = true, Margin = new Padding(0, 0, 0, 6) };
            ligneSource.Controls.Add(new Label { Text = "Ancien SSD :", AutoSize = true, Margin = new Padding(0, 7, 6, 0), Font = new Font(Font, FontStyle.Bold) });
            cmbSource = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 320 };
            cmbSource.SelectionChangeCommitted += (s, e) => { var d = cmbSource.SelectedItem as Lecteur; Actualiser(d == null ? '\0' : d.Lettre); };
            btnActualiser = new Button { Text = "Actualiser", AutoSize = true };
            btnActualiser.Click += (s, e) => Actualiser('\0');
            ligneSource.Controls.Add(cmbSource); ligneSource.Controls.Add(btnActualiser);
            grilleOpt.Controls.Add(ligneSource);
            var groupe = new GroupBox { Text = "Étapes de la restauration", Dock = DockStyle.Fill, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Padding = new Padding(10, 6, 10, 6) };
            var grille = new TableLayoutPanel { Dock = DockStyle.Top, ColumnCount = 2, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink };
            grille.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50)); grille.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            for (int i = 0; i < Etapes.GetLength(0); i++)
            {
                var c = new CheckBox { Text = Etapes[i, 1], Tag = Etapes[i, 0], Checked = true, AutoSize = true, Margin = new Padding(3) };
                c.CheckedChanged += (s, e) => { MajBoutonPrincipal(); MajPuces(); };
                cases.Add(c); grille.Controls.Add(c);
            }
            groupe.Controls.Add(grille);
            grilleOpt.Controls.Add(groupe);
            options.Controls.Add(grilleOpt);
            pageAccueil.Controls.Add(options, 0, 4);

            // Progression
            zoneProg = new Panel { AutoSize = true, Dock = DockStyle.Fill, Visible = false, Margin = new Padding(0, 4, 0, 6) };
            var grilleProg = new TableLayoutPanel { Dock = DockStyle.Top, AutoSize = true, ColumnCount = 2 };
            grilleProg.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100)); grilleProg.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            lblEtape = new Label { AutoSize = true, Text = "Prêt.", Font = new Font(Font, FontStyle.Bold), Margin = new Padding(0, 0, 0, 6), Anchor = AnchorStyles.Left };
            lienDetail = new LinkLabel { Text = "Afficher le détail", AutoSize = true, LinkColor = Bleu, Anchor = AnchorStyles.Right, Margin = new Padding(0, 0, 0, 6) };
            lienDetail.LinkClicked += (s, e) => { journal.Visible = !journal.Visible; lienDetail.Text = journal.Visible ? "Masquer le détail" : "Afficher le détail"; };
            barre = new ProgressBar { Dock = DockStyle.Fill, Height = 10, Minimum = 0, Maximum = 100, Margin = Padding.Empty };
            grilleProg.Controls.Add(lblEtape, 0, 0); grilleProg.Controls.Add(lienDetail, 1, 0);
            grilleProg.Controls.Add(barre, 0, 1); grilleProg.SetColumnSpan(barre, 2);
            zoneProg.Controls.Add(grilleProg);
            pageAccueil.Controls.Add(zoneProg, 0, 5);

            journal = new TextBox { Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, Dock = DockStyle.Fill, Font = new Font("Consolas", 9f), BackColor = Color.FromArgb(250, 250, 250), WordWrap = true, Visible = false, MinimumSize = new Size(0, 80) };
            pageAccueil.Controls.Add(journal, 0, 6);

            // Résultat
            ligneRes = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, Margin = new Padding(0, 8, 0, 0), Visible = false };
            lblResultat = new Label { AutoSize = true, Font = new Font(Font.FontFamily, 10.5f, FontStyle.Bold), Margin = new Padding(0, 8, 12, 0) };
            btnRapport = new Button { Text = "Ouvrir le rapport", AutoSize = true, Enabled = false };
            btnRapport.Click += (s, e) => Ouvrir(rapport);
            btnJournal = new Button { Text = "Ouvrir le journal des copies", AutoSize = true, Enabled = false };
            btnJournal.Click += (s, e) => Ouvrir(journalCopies);
            btnSupprimer = new Button { Text = "Effacer le dossier Migration", AutoSize = true, Enabled = false, ForeColor = Brique };
            btnSupprimer.Click += (s, e) => SupprimerMigration();
            ligneRes.Controls.Add(lblResultat); ligneRes.Controls.Add(btnRapport); ligneRes.Controls.Add(btnJournal); ligneRes.Controls.Add(btnSupprimer);
            pageAccueil.Controls.Add(ligneRes, 0, 7);
        }

        void ConstruireFin()
        {
            pageFin = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, Padding = new Padding(40, 24, 40, 16), BackColor = Color.White, Visible = false, Margin = Padding.Empty };
            pageFin.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            pageFin.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            pageFin.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            // Contenu reconstruit à chaque fin d'export (cartes selon la clé BitLocker et les points à reprendre)
            finContenu = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, AutoScroll = true, Margin = Padding.Empty };
            finContenu.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            pageFin.Controls.Add(finContenu, 0, 0);

            var basFin = new TableLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, ColumnCount = 3, Margin = new Padding(0, 12, 0, 0) };
            basFin.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            basFin.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize)); basFin.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            var lienJournal = new LinkLabel { Text = "Voir le détail de l'export", AutoSize = true, LinkColor = Ocre, Anchor = AnchorStyles.Left };
            lienJournal.LinkClicked += (s, e) => AfficherJournal();
            var btnOuvrir = new BoutonRond { Text = "Ouvrir C:\\Migration", Contour = true, Couleur = Encre, AutoSize = true, Padding = new Padding(16, 10, 16, 10), Margin = new Padding(0, 0, 10, 0) };
            btnOuvrir.Click += (s, e) => Ouvrir(@"C:\Migration");
            var btnFermer = new BoutonRond { Text = "Fermer", Couleur = Encre, AutoSize = true, Padding = new Padding(24, 10, 24, 10), Font = new Font(Font, FontStyle.Bold) };
            btnFermer.Click += (s, e) => Close();
            basFin.Controls.Add(lienJournal, 0, 0); basFin.Controls.Add(btnOuvrir, 1, 0); basFin.Controls.Add(btnFermer, 2, 0);
            pageFin.Controls.Add(basFin, 0, 1);
        }

        class Lecteur
        {
            public char Lettre; public string Texte;
            public override string ToString() { return Texte; }
        }

        // ------------------------------------------------------------------ détection et affichage
        void Actualiser(char forcee)
        {
            etat = Etat.Detecter(forcee);
            cmbSource.Items.Clear();
            foreach (var d in DriveInfo.GetDrives().Where(x => x.IsReady && x.Name[0] != 'C' &&
                         (x.DriveType == DriveType.Fixed || x.DriveType == DriveType.Removable)))
            {
                string nom = string.IsNullOrEmpty(d.VolumeLabel) ? "Disque" : d.VolumeLabel;
                cmbSource.Items.Add(new Lecteur { Lettre = d.Name[0], Texte = string.Format("{0}:\\  {1}  ({2:N0} Go)", d.Name[0], nom, d.TotalSize / 1e9) });
            }
            foreach (Lecteur l in cmbSource.Items) if (l.Lettre == etat.Source) cmbSource.SelectedItem = l;

            bool branche = etat.Source != '\0';
            bool autreDisque = etat.Source != sourcePrecedente;
            sourcePrecedente = etat.Source;
            for (int i = 0; i < cases.Count; i++)
            {
                bool besoinMigration = Etapes[i, 2] == "1";
                bool dispo = branche && (!besoinMigration || etat.ExportTrouve);
                if ((string)cases[i].Tag == "Axisante" && !etat.Axisante) dispo = false;
                cases[i].Enabled = dispo && processus == null;
                if (!dispo) cases[i].Checked = false;
                else if (autreDisque) cases[i].Checked = true;   // nouveau disque : tout coché ; sinon on garde les choix
            }
            Afficher();
        }

        static string Duree(DateTime depuis)
        {
            double jours = (DateTime.Now - depuis).TotalDays;
            if (jours < 1) return "aujourd'hui";
            if (jours < 60) return string.Format("il y a {0} jour{1}", (int)jours, (int)jours > 1 ? "s" : "");
            if (jours < 730) return string.Format("depuis {0} mois", (int)(jours / 30.4));
            return string.Format("depuis {0} ans", (int)(jours / 365.25));
        }

        void Afficher()
        {
            if (etat == null) return;
            bool branche = etat.Source != '\0';
            modeNouveau = modeForce ?? (branche || etat.WindowsRecent);
            pageFin.Visible = false; pageAccueil.Visible = true; pied.Visible = true;
            ((TableLayoutPanel)pageAccueil.Parent).RowStyles[1].Height = 100;
            ((TableLayoutPanel)pageAccueil.Parent).RowStyles[2].Height = 0;

            var raisons = new List<string>();
            if (etat.InstallWindows.HasValue) raisons.Add("Windows installé " + Duree(etat.InstallWindows.Value));
            bandeau.Coche = false;

            if (modeNouveau)
            {
                bandeau.Accent = Bleu;
                bandeau.SousTitre = "Ce PC est le"; bandeau.Titre = "Nouveau poste";
                bandeau.Pilules = new List<Pilule> {
                    branche ? new Pilule("Ancien SSD (" + etat.Source + ":)", StylePilule.Voile) : new Pilule("Ancien SSD : à brancher", StylePilule.Pointille),
                    new Pilule("Ce PC (nouveau SSD)", StylePilule.Clair) };
                if (branche && etat.ExportTrouve)
                    raisons.Add("Export trouvé sur " + etat.Source + ":" + (etat.DateExport.HasValue ? " (" + etat.DateExport.Value.ToString("dd/MM") + ")" : ""));
                else if (branche) raisons.Add("Ancien SSD sur " + etat.Source + ": (sans export)");
                else raisons.Add("Ancien SSD non trouvé");
                if (etat.Axisante) raisons.Add("Axisanté sur l'ancien SSD");
                if (etat.Profil.Length > 0) raisons.Add("Profil " + etat.Profil);

                btnPrincipal.Couleur = Bleu;
                lblDescription.Text = branche
                    ? "Logiciels, Wi-Fi, fichiers, Firefox, imprimantes, Axisanté et raccourcis. L'ancien SSD doit rester branché jusqu'à la fin." +
                      (etat.ExportTrouve ? "" : "\nPas de dossier Migration sur ce disque : logiciels, Wi-Fi et imprimantes ne pourront pas être restaurés.")
                    : "Branchez l'ancien SSD en USB (boîtier ou adaptateur), attendez qu'il apparaisse dans l'Explorateur, puis cliquez sur le bouton.";
                lblNote.Visible = false;
                lblPied.Text = "Ce n'est pas le bon PC ? Si vous êtes encore sur l'ancien SSD, commencez par l'export.";
                btnBascule.Text = "Exporter l'ancien poste"; btnBascule.Couleur = Rouge;
            }
            else
            {
                bandeau.Accent = Rouge;
                bandeau.SousTitre = "Ce PC est l'"; bandeau.Titre = "Ancien poste";
                bandeau.Pilules = new List<Pilule> {
                    new Pilule("Ce PC (ancien SSD)", StylePilule.Clair), new Pilule("C:\\Migration", StylePilule.Voile),
                    new Pilule("Nouveau SSD, plus tard", StylePilule.Pointille) };
                raisons.Add(etat.ExportLocal ? "Export déjà fait" + (etat.DateExport.HasValue ? " le " + etat.DateExport.Value.ToString("dd/MM") : "") : "Aucun export trouvé");
                if (etat.AxisanteLocal) raisons.Add("Axisanté installé");

                btnPrincipal.Couleur = RougeBouton;
                lblDescription.Text = "Prépare le dossier C:\\Migration en quelques minutes. Rien n'est modifié ni supprimé sur ce PC.";
                lblNote.Text = "ⓘ  Vos fichiers, Firefox et Axisanté restent sur l'ancien SSD : ils seront recopiés directement pendant la restauration. " +
                               "Ne formatez donc pas l'ancien SSD, installez Windows sur le nouveau.";
                lblNote.Visible = true;
                options.Visible = false; lienPerso.Text = "Personnaliser";
                lblPied.Text = "Ce n'est pas le bon PC ? Si Windows vient d'être installé sur le nouveau SSD, passez à la restauration.";
                btnBascule.Text = "Restaurer sur ce PC"; btnBascule.Couleur = Bleu;
            }
            bandeau.Raisons = raisons;
            bandeau.Maj();
            MajPuces();
            MajBoutonPrincipal();
            btnBascule.Invalidate();
            pageAccueil.PerformLayout();
        }

        void MajPuces()
        {
            lignePuces.SuspendLayout();
            lignePuces.Controls.Clear();
            if (modeNouveau)
            {
                var choisies = cases.Where(c => c.Enabled && c.Checked).ToList();
                lignePuces.Visible = etat != null && etat.Source != '\0';
                lblInclus.Text = "Inclus :";
                lignePuces.Controls.Add(lblInclus);
                foreach (var c in choisies)
                    lignePuces.Controls.Add(new Puce(Etapes[cases.IndexOf(c), 3], FondPuceBleu) { Font = new Font(Font.FontFamily, 9f) });
                if (choisies.Count == 0) lignePuces.Controls.Add(new Label { Text = "aucune étape", AutoSize = true, ForeColor = Gris, Margin = new Padding(0, 6, 6, 0) });
                lignePuces.Controls.Add(lienPerso);
            }
            else
            {
                lignePuces.Visible = true;
                lblInclus.Text = "Exporté :";
                lignePuces.Controls.Add(lblInclus);
                foreach (var t in new[] { "Liste des logiciels", "Wi-Fi", "Imprimantes", "Lecteurs réseau", "Clé BitLocker" })
                    lignePuces.Controls.Add(new Puce(t, FondPuceRouge) { Font = new Font(Font.FontFamily, 9f) });
            }
            lignePuces.ResumeLayout();
        }

        void MajBoutonPrincipal()
        {
            if (etat == null) return;
            if (modeNouveau)
            {
                if (etat.Source == '\0') { btnPrincipal.Text = "↻  Rechercher l'ancien SSD"; btnPrincipal.Enabled = processus == null; }
                else
                {
                    var actives = cases.Where(c => c.Enabled).ToList();
                    int cochees = actives.Count(c => c.Checked);
                    btnPrincipal.Enabled = processus == null && cochees > 0;
                    btnPrincipal.Text = cochees == actives.Count ? "↑  Tout restaurer sur ce PC" : "↑  Restaurer les étapes cochées";
                }
            }
            else
            {
                btnPrincipal.Enabled = processus == null;
                btnPrincipal.Text = etat.ExportLocal ? "↓  Refaire l'export" : "↓  Exporter cet ancien poste";
            }
            btnPrincipal.Invalidate();
        }

        // ------------------------------------------------------------------ actions
        void ActionPrincipale()
        {
            if (!modeNouveau) Exporter();
            else if (etat.Source == '\0') Actualiser('\0');
            else Restaurer();
        }

        void Restaurer()
        {
            var choisies = cases.Where(c => c.Enabled && c.Checked).Select(c => (string)c.Tag).ToList();
            if (choisies.Contains("Axisante"))
            {
                var r = MessageBox.Show(this,
                    "Les dossiers Axisanté du nouveau poste vont être REMPLACÉS par ceux de l'ancien SSD.\n\n" +
                    "• Axisanté doit être fermé.\n• Le contenu actuel sera d'abord sauvegardé dans C:\\Sauvegarde-Axisante-….\n" +
                    "• La copie est refusée si les versions d'Axisanté diffèrent.\n\nContinuer ?",
                    "Axisanté", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2);
                if (r != DialogResult.Yes) return;
            }
            string args = string.Format("-Source '{0}:\\' -Etapes '{1}' -Confirme", etat.Source, string.Join(",", choisies));
            derniereRestaurationComplete = choisies.Contains("Logiciels") && choisies.Contains("Wifi") && choisies.Contains("Imprimantes");
            Lancer("2-restaurer-nouveau.ps1", args, choisies.Count);
        }

        void Exporter()
        {
            // Un ancien SSD branché sur ce PC : on est sans doute sur le nouveau poste
            if (etat.Source != '\0' &&
                MessageBox.Show(this, "Un ancien SSD est branché (" + etat.Source + ":) : ce PC semble être le NOUVEAU poste. L'export se fait sur l'ANCIEN poste.\n\nExporter quand même ?",
                    "Export", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes)
                return;
            derniereRestaurationComplete = false;
            Lancer("1-export-ancien.ps1", "", 5);
        }

        void Lancer(string script, string args, int nbEtapes)
        {
            dernierScript = script; derniersArgs = args; dernierNbEtapes = nbEtapes;
            dossierTemp = Path.Combine(Path.GetTempPath(), "MigrationSSD-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            Directory.CreateDirectory(dossierTemp);
            string chemin = Path.Combine(dossierTemp, script);
            using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream(script))
            using (var f = File.Create(chemin))
            {
                var bom = new byte[] { 0xEF, 0xBB, 0xBF };
                var debut = new byte[3];
                int lus = s.Read(debut, 0, 3);
                if (!(lus == 3 && debut.SequenceEqual(bom))) f.Write(bom, 0, 3);   // BOM requis par PowerShell 5.1
                f.Write(debut, 0, lus);
                s.CopyTo(f);
            }
            fichierResultat = Path.Combine(dossierTemp, "resultat.txt");
            args = (args + " -Resultat '" + fichierResultat.Replace("'", "''") + "'").Trim();

            string commande = "[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false); " +
                              "& '" + chemin.Replace("'", "''") + "' " + args + "; exit $LASTEXITCODE";
            var psi = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                "-NoProfile -ExecutionPolicy Bypass -Command \"" + commande.Replace("\"", "\\\"") + "\"")
            {
                UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true,
                StandardOutputEncoding = new UTF8Encoding(false), StandardErrorEncoding = new UTF8Encoding(false),
            };

            journal.Clear(); rapport = null; dossierMigration = null; journalCopies = null;
            lblResultat.Text = ""; ligneRes.Visible = false;
            btnRapport.Enabled = btnJournal.Enabled = btnSupprimer.Enabled = false;
            zoneProg.Visible = true;
            barre.Value = 0; barre.Maximum = Math.Max(1, nbEtapes);
            lblEtape.Text = "Démarrage…";
            processus = new Process { StartInfo = psi, EnableRaisingEvents = true };
            processus.OutputDataReceived += (s, e) => { if (e.Data != null) BeginInvoke((Action)(() => Ligne(e.Data, false))); };
            processus.ErrorDataReceived += (s, e) => { if (e.Data != null) BeginInvoke((Action)(() => Ligne(e.Data, true))); };
            processus.Exited += (s, e) => BeginInvoke((Action)Fin);
            Verrouiller(true);
            try
            {
                processus.Start();
                processus.StandardInput.Close();   // aucune question ne doit bloquer le script
                processus.BeginOutputReadLine(); processus.BeginErrorReadLine();
            }
            catch (Exception ex)
            {
                processus = null; Verrouiller(false);
                Resultat("Impossible de lancer PowerShell : " + ex.Message, Brique);
            }
        }

        // « Étape 3/8 : Fichiers » (restauration) ou « 3/5 Imprimantes... » (export)
        static readonly Regex ReEtape = new Regex(@"^(?:Étape (\d{1,2})/(\d{1,2}) : |(\d)/(\d) )(.*)$");

        void Ligne(string texte, bool erreur)
        {
            journal.AppendText((erreur ? "! " : "") + texte + Environment.NewLine);
            var m = ReEtape.Match(texte.Trim());
            int n, total;
            if (m.Success &&
                int.TryParse(m.Groups[1].Success ? m.Groups[1].Value : m.Groups[3].Value, out n) &&
                int.TryParse(m.Groups[2].Success ? m.Groups[2].Value : m.Groups[4].Value, out total) && total > 0)
            {
                barre.Maximum = total;
                barre.Value = Math.Min(total, Math.Max(0, n - 1));
                lblEtape.Text = string.Format("Étape {0} sur {1} : {2}", n, total, m.Groups[5].Value.TrimEnd(new[] { '.' }));
            }
        }

        void Fin()
        {
            int code = 1;
            try { processus.WaitForExit(); code = processus.ExitCode; } catch { }   // vide aussi la sortie asynchrone
            processus.Dispose(); processus = null;
            barre.Value = barre.Maximum;
            bool export = dernierScript.StartsWith("1-");
            Verrouiller(false);

            var lignesKo = new List<string>();
            var cles = new List<string[]>();
            if (File.Exists(fichierResultat))
            {
                foreach (var l in File.ReadAllLines(fichierResultat, Encoding.UTF8))
                {
                    var c = l.Split(new[] { '\t' });
                    if (c[0] == "Code" && c.Length > 1) int.TryParse(c[1], out code);
                    else if (c[0] == "Rapport" && c.Length > 1 && c[1].Length > 0) rapport = c[1];
                    else if (c[0] == "Migration" && c.Length > 1 && c[1].Length > 0) dossierMigration = c[1];
                    else if (c[0] == "Journal" && c.Length > 1 && c[1].Length > 0) journalCopies = c[1];
                    else if (c[0] == "Etape" && c.Length > 3 && c[1] == "KO") lignesKo.Add(c[2] + " : " + c[3]);
                    else if (c[0] == "BitLocker" && c.Length > 2) cles.Add(new[] { c[1], c[2] });
                    else if (c[0] == "Reprendre" && c.Length > 1) lignesKo.Add(c[1]);
                }
            }
            try { Directory.Delete(dossierTemp, true); } catch { }

            lblEtape.Text = "Terminé.";
            if (export && code != 1) { AfficherFinExport(code, cles, lignesKo); return; }

            ligneRes.Visible = true;
            if (code == 0) Resultat("✔ Terminé sans erreur", Vert);
            else if (code == 2) Resultat("⚠ Terminé : " + lignesKo.Count + " point(s) à reprendre (voir le rapport)", Ocre);
            else Resultat("✖ Arrêté sur une erreur" + (lignesKo.Count > 0 ? " : " + lignesKo.Last() : ""), Brique);
            if (!export)
            {
                // Le bandeau annonce le résultat de la restauration
                bandeau.Accent = code == 0 ? Vert : code == 2 ? Ocre : Brique;
                bandeau.Coche = code == 0;
                bandeau.Pilules = new List<Pilule>();
                bandeau.SousTitre = code == 0 ? "Ce PC est prêt" : code == 2 ? lignesKo.Count + " point(s) à reprendre, voir le rapport" : "La restauration s'est arrêtée";
                bandeau.Titre = code == 1 ? "Restauration arrêtée" : "Restauration terminée";
                bandeau.Raisons = new List<string>();
                bandeau.Maj();
            }

            btnRapport.Enabled = rapport != null && File.Exists(rapport);
            btnJournal.Enabled = journalCopies != null && File.Exists(journalCopies);
            // Effacement proposé seulement si tout est OK et que tout ce qui lit Migration a été restauré
            btnSupprimer.Enabled = code == 0 && derniereRestaurationComplete && dossierMigration != null && Directory.Exists(dossierMigration);

            string manque = lignesKo.FirstOrDefault(k => k.Contains("Espace insuffisant"));
            if (code == 1 && manque != null &&
                MessageBox.Show(this, manque + "\n\nContinuer quand même ? Le disque risque de se remplir pendant la copie.",
                    "Espace disque", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) == DialogResult.Yes)
            {
                Lancer(dernierScript, derniersArgs + " -IgnorerEspace", dernierNbEtapes);
                return;
            }
            if (btnRapport.Enabled && code != 1) Ouvrir(rapport);
        }

        // Écran « Export terminé / Avant d'éteindre ce PC »
        void AfficherFinExport(int code, List<string[]> cles, List<string> aReprendre)
        {
            bandeau.Accent = code == 0 ? Vert : Ocre;
            bandeau.Coche = code == 0;
            bandeau.Pilules = new List<Pilule>();
            bandeau.SousTitre = code == 0 ? "Tout est dans C:\\Migration. Aucun point à reprendre." : aReprendre.Count + " point(s) à reprendre, voir ci-dessous.";
            bandeau.Titre = "Export terminé";
            bandeau.Raisons = new List<string>();
            bandeau.Maj();

            finContenu.SuspendLayout();
            finContenu.Controls.Clear(); finContenu.RowStyles.Clear();
            finContenu.Controls.Add(new Label { Text = "Avant d'éteindre ce PC", AutoSize = true, Font = new Font(Font.FontFamily, 13f, FontStyle.Bold), Margin = new Padding(0, 0, 0, 12) });
            int n = 0;
            if (aReprendre.Count > 0)
            {
                var c = Carte(++n, Ocre, 2, "À reprendre avant de changer de disque");
                c.Item2.Controls.Add(Texte("• " + string.Join("\n• ", aReprendre), 0, FontStyle.Regular, Gris));
                finContenu.Controls.Add(c.Item1);
            }
            if (cles.Count > 0)
            {
                var c = Carte(++n, Ocre, 2, "Notez la clé BitLocker ailleurs que sur ce PC (papier, téléphone)");
                var t = new TextBox
                {
                    ReadOnly = true, Multiline = true, BorderStyle = BorderStyle.None, BackColor = Color.FromArgb(251, 243, 236),
                    ForeColor = Color.FromArgb(111, 51, 5), Font = new Font("Consolas", 12f), Dock = DockStyle.Fill, Margin = new Padding(0, 0, 0, 8),
                    Text = string.Join(Environment.NewLine, cles.Select(x => x[0] + "  " + x[1])),
                };
                t.Height = (int)(t.Font.GetHeight() * cles.Count) + 12;
                c.Item2.Controls.Add(t);
                c.Item2.Controls.Add(new CheckBox { Text = "J'ai noté la clé", AutoSize = true });
                finContenu.Controls.Add(c.Item1);
            }
            {
                var c = Carte(++n, Color.FromArgb(213, 219, 227), 1, "Exportez les mots de passe Edge et Chrome en CSV dans C:\\Migration");
                c.Item2.Controls.Add(Texte("Inutile si la synchronisation du navigateur est active. Firefox est récupéré automatiquement.", 9f, FontStyle.Regular, Gris));
                var boutons = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, Margin = Padding.Empty };
                var edge = new BoutonRond { Text = "Ouvrir Edge", Contour = true, Couleur = Color.FromArgb(61, 70, 82), AutoSize = true, Padding = new Padding(14, 7, 14, 7), Rayon = 6 };
                edge.Click += (s, e) => Navigateur("msedge.exe", "edge://settings/passwords");
                var chrome = new BoutonRond { Text = "Ouvrir Chrome", Contour = true, Couleur = Color.FromArgb(61, 70, 82), AutoSize = true, Padding = new Padding(14, 7, 14, 7), Rayon = 6 };
                chrome.Click += (s, e) => Navigateur("chrome.exe", "chrome://password-manager/settings");
                boutons.Controls.Add(edge); boutons.Controls.Add(chrome);
                c.Item2.Controls.Add(boutons);
                finContenu.Controls.Add(c.Item1);
            }
            {
                var c = Carte(++n, Color.FromArgb(213, 219, 227), 1, "Ensuite : changez de disque");
                c.Item2.Controls.Add(Texte("Éteignez, installez le nouveau SSD et Windows 11 dessus (ancien SSD débranché). " +
                    "Branchez ensuite l'ancien SSD en USB et relancez l'assistant : il proposera la restauration.", 9f, FontStyle.Regular, Gris));
                finContenu.Controls.Add(c.Item1);
            }
            // Lignes à leur taille, puis une ligne vide qui prend le reste (sinon la dernière carte s'étire)
            for (int i = 0; i < finContenu.Controls.Count; i++) finContenu.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            finContenu.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            finContenu.Controls.Add(new Panel { Height = 0, Margin = Padding.Empty });
            finContenu.ResumeLayout();

            var racine = (TableLayoutPanel)pageAccueil.Parent;
            pageAccueil.Visible = false; pied.Visible = false; pageFin.Visible = true;
            racine.RowStyles[1].Height = 0; racine.RowStyles[2].Height = 100;
        }

        // Carte numérotée : renvoie le cadre et la grille où ajouter le contenu
        Tuple<Cadre, TableLayoutPanel> Carte(int numero, Color bord, float epaisseur, string titre)
        {
            bool forte = epaisseur > 1;
            var cadre = new Cadre
            {
                Numero = numero, Bord = bord, Epaisseur = epaisseur, Dock = DockStyle.Fill, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink,
                Padding = new Padding(60, 14, 18, 16), Margin = new Padding(0, 0, 0, 12),
                CouleurNumero = forte ? bord : Color.FromArgb(233, 237, 242), TexteNumero = forte ? Color.White : Color.FromArgb(61, 70, 82),
            };
            var grille = new TableLayoutPanel { Dock = DockStyle.Top, AutoSize = true, ColumnCount = 1, BackColor = Color.White };
            grille.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            grille.Controls.Add(Texte(titre, 10.5f, FontStyle.Bold));
            cadre.Controls.Add(grille);
            return Tuple.Create(cadre, grille);
        }

        void Navigateur(string exe, string adresse)
        {
            try { Process.Start(new ProcessStartInfo(exe, adresse) { UseShellExecute = true }); }
            catch { MessageBox.Show(this, "Navigateur introuvable sur ce PC. Ouvrez-le à la main et allez à l'adresse :\n" + adresse, "Mots de passe"); }
        }

        void AfficherJournal()
        {
            var f = new Form { Text = "Détail de l'export", Size = new Size(760, 520), StartPosition = FormStartPosition.CenterParent, Font = Font };
            f.Controls.Add(new TextBox { Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Both, Dock = DockStyle.Fill, Font = new Font("Consolas", 9f), Text = journal.Text, WordWrap = false });
            f.ShowDialog(this);
        }

        void Resultat(string texte, Color couleur) { lblResultat.Text = texte; lblResultat.ForeColor = couleur; ligneRes.Visible = true; }

        void Verrouiller(bool occupe)
        {
            cmbSource.Enabled = btnActualiser.Enabled = btnBascule.Enabled = !occupe;
            UseWaitCursor = occupe;
            if (occupe) { foreach (var c in cases) c.Enabled = false; btnPrincipal.Enabled = false; btnPrincipal.Invalidate(); btnBascule.Invalidate(); }
            else Actualiser(etat.Source);   // réactive les cases selon le disque, en gardant les choix
        }

        void SupprimerMigration()
        {
            if (MessageBox.Show(this,
                    "Le dossier " + dossierMigration + " contient les mots de passe Wi-Fi en clair, et peut-être les fichiers CSV des mots de passe Chrome / Edge.\n\n" +
                    "Avez-vous importé les CSV dans les navigateurs ? Le dossier sera définitivement effacé.",
                    "Effacer le dossier Migration", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes)
                return;
            try { Directory.Delete(dossierMigration, true); Resultat("Dossier Migration effacé.", Vert); btnSupprimer.Enabled = false; }
            catch (Exception ex) { Resultat("Effacement incomplet : " + ex.Message, Brique); }
        }

        void Ouvrir(string chemin)
        {
            try { if (chemin != null) Process.Start(new ProcessStartInfo(chemin) { UseShellExecute = true }); }
            catch (Exception ex) { MessageBox.Show(this, ex.Message, "Ouverture impossible"); }
        }

        void Fermeture(object s, FormClosingEventArgs e)
        {
            if (processus == null) return;
            // Fermer couperait la sortie du script en pleine copie (Axisanté compris) : on attend la fin
            MessageBox.Show(this, "Une opération est en cours. Attendez qu'elle se termine avant de fermer la fenêtre.",
                "Migration en cours", MessageBoxButtons.OK, MessageBoxIcon.Information);
            e.Cancel = true;
        }
    }
}
