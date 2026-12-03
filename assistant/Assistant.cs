// Migration SSD : assistant fenêtré (WinForms, .NET Framework 4).
// Les scripts PowerShell sont embarqués en ressources, extraits dans %TEMP% puis lancés
// en mode sans questions (-Confirme) : les confirmations se font dans la fenêtre.
// La version (VersionInfo.Numero) est générée par build.sh à partir du fichier VERSION.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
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
        public bool WindowsRecent;     // Windows installé depuis moins de 7 jours
        public bool Axisante;          // Axisanté présent sur l'ancien SSD
        public string Profil = "";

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
            e.WindowsRecent = WindowsInstalleRecemment();
            if (e.Source != '\0')
            {
                string r = e.Source + @":\";
                e.Axisante = Directory.Exists(r + @"Program Files\AxiSoftware") || Directory.Exists(r + @"Program Files (x86)\AxiSoftware");
                try { if (e.ExportTrouve) e.Profil = File.ReadAllLines(r + @"Migration\utilisateur.txt", Encoding.Default).FirstOrDefault() ?? ""; }
                catch { }
                e.Profil = e.Profil.Trim().TrimStart(new[] { '\uFEFF' });
            }
            return e;
        }

        static bool WindowsInstalleRecemment()
        {
            try
            {
                using (var k = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64)
                                          .OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion"))
                {
                    object v = k == null ? null : k.GetValue("InstallDate");
                    if (v == null) return false;
                    var date = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(Convert.ToInt64(v));
                    return (DateTime.UtcNow - date).TotalDays < 7;
                }
            }
            catch { return false; }
        }
    }

    class Fenetre : Form
    {
        static readonly Color Bleu = Color.FromArgb(15, 98, 201), Vert = Color.FromArgb(47, 122, 74),
                              Ocre = Color.FromArgb(176, 122, 18), Brique = Color.FromArgb(200, 55, 30);

        // Étapes du script 2 : nom technique, libellé, besoin du dossier Migration
        static readonly string[,] Etapes = {
            { "Logiciels",   "Logiciels (winget)",            "1" },
            { "Wifi",        "Profils Wi-Fi",                 "1" },
            { "Fichiers",    "Bureau, Documents, Images…",    "0" },
            { "Firefox",     "Firefox (mots de passe)",       "0" },
            { "AppData",     "Ancien AppData (à côté)",       "0" },
            { "Imprimantes", "Imprimantes, lecteurs réseau",  "1" },
            { "Axisante",    "Axisanté (remplace)",           "0" },
            { "Raccourcis",  "Raccourcis vers C:\\",          "0" },
        };

        Label lblPoste, lblDetail, lblEtape, lblResultat;
        ComboBox cmbSource;
        Button btnRestaurer, btnExporter, btnActualiser, btnRapport, btnJournal, btnSupprimer;
        readonly List<CheckBox> cases = new List<CheckBox>();
        ProgressBar barre;
        TextBox journal;
        Etat etat;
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
            MinimumSize = new Size(720, 640);
            Size = new Size(820, 720);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.White;
            Construire();
            Shown += (s, e) => Actualiser('\0');
            FormClosing += Fermeture;
        }

        void Construire()
        {
            var racine = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, Padding = new Padding(16), BackColor = Color.White };
            racine.RowStyles.Add(new RowStyle(SizeType.AutoSize));     // état du poste
            racine.RowStyles.Add(new RowStyle(SizeType.AutoSize));     // ancien SSD
            racine.RowStyles.Add(new RowStyle(SizeType.AutoSize));     // boutons principaux
            racine.RowStyles.Add(new RowStyle(SizeType.AutoSize));     // étapes
            racine.RowStyles.Add(new RowStyle(SizeType.AutoSize));     // progression
            racine.RowStyles.Add(new RowStyle(SizeType.Percent, 100)); // journal
            racine.RowStyles.Add(new RowStyle(SizeType.AutoSize));     // résultat
            Controls.Add(racine);

            // État du poste
            var bandeau = new Panel { Dock = DockStyle.Fill, BackColor = Color.FromArgb(243, 243, 243), Padding = new Padding(12), AutoSize = true, Margin = new Padding(0, 0, 0, 10) };
            lblPoste = new Label { AutoSize = true, Font = new Font(Font.FontFamily, 13f, FontStyle.Bold), Dock = DockStyle.Top };
            lblDetail = new Label { AutoSize = true, Dock = DockStyle.Top, ForeColor = Color.FromArgb(70, 70, 70), Padding = new Padding(0, 4, 0, 0), MaximumSize = new Size(700, 0) };
            Resize += (s, e) => lblDetail.MaximumSize = new Size(Math.Max(200, ClientSize.Width - 70), 0);
            bandeau.Controls.Add(lblDetail); bandeau.Controls.Add(lblPoste);
            racine.Controls.Add(bandeau);

            // Choix de l'ancien SSD
            var ligneSource = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, WrapContents = true, Margin = new Padding(0, 0, 0, 6) };
            ligneSource.Controls.Add(new Label { Text = "Ancien SSD :", AutoSize = true, Margin = new Padding(0, 7, 6, 0) });
            cmbSource = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 320 };
            cmbSource.SelectionChangeCommitted += (s, e) => { var d = cmbSource.SelectedItem as Lecteur; Actualiser(d == null ? '\0' : d.Lettre); };
            btnActualiser = new Button { Text = "Actualiser", AutoSize = true };
            btnActualiser.Click += (s, e) => Actualiser('\0');
            ligneSource.Controls.Add(cmbSource); ligneSource.Controls.Add(btnActualiser);
            racine.Controls.Add(ligneSource);

            // Boutons principaux
            var ligneBoutons = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, Margin = new Padding(0, 4, 0, 8) };
            btnRestaurer = new Button { Text = "Tout restaurer", AutoSize = true, Padding = new Padding(18, 8, 18, 8), BackColor = Bleu, ForeColor = Color.White, FlatStyle = FlatStyle.Flat, Font = new Font(Font.FontFamily, 11f, FontStyle.Bold) };
            btnRestaurer.FlatAppearance.BorderSize = 0;
            btnRestaurer.EnabledChanged += (s, e) =>
            {
                btnRestaurer.BackColor = btnRestaurer.Enabled ? Bleu : Color.FromArgb(225, 225, 225);
                btnRestaurer.ForeColor = btnRestaurer.Enabled ? Color.White : Color.FromArgb(120, 120, 120);
            };
            btnRestaurer.Click += (s, e) => Restaurer();
            btnExporter = new Button { Text = "Exporter cet ancien poste", AutoSize = true, Padding = new Padding(12, 6, 12, 6), Margin = new Padding(12, 3, 3, 3) };
            btnExporter.Click += (s, e) => Exporter();
            ligneBoutons.Controls.Add(btnRestaurer); ligneBoutons.Controls.Add(btnExporter);
            racine.Controls.Add(ligneBoutons);

            // Étapes à cocher
            var groupe = new GroupBox { Text = "Étapes de la restauration", Dock = DockStyle.Top, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Padding = new Padding(10, 6, 10, 6) };
            var grille = new TableLayoutPanel { Dock = DockStyle.Top, ColumnCount = 2, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink };
            grille.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50)); grille.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            for (int i = 0; i < Etapes.GetLength(0); i++)
            {
                var c = new CheckBox { Text = Etapes[i, 1], Tag = Etapes[i, 0], Checked = true, AutoSize = true, Margin = new Padding(3, 3, 3, 3) };
                c.CheckedChanged += (s, e) => MajBoutonRestaurer();
                cases.Add(c); grille.Controls.Add(c);
            }
            groupe.Controls.Add(grille);
            racine.Controls.Add(groupe);

            // Progression
            var ligneProg = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, AutoSize = true, Margin = new Padding(0, 8, 0, 4) };
            lblEtape = new Label { AutoSize = true, Text = "Prêt.", Margin = new Padding(0, 0, 0, 4) };
            barre = new ProgressBar { Dock = DockStyle.Fill, Height = 12, Minimum = 0, Maximum = 100 };
            ligneProg.Controls.Add(lblEtape); ligneProg.Controls.Add(barre);
            racine.Controls.Add(ligneProg);

            // Journal
            journal = new TextBox { Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, Dock = DockStyle.Fill, Font = new Font("Consolas", 9f), BackColor = Color.FromArgb(250, 250, 250), WordWrap = true };
            racine.Controls.Add(journal);

            // Résultat
            var ligneRes = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, Margin = new Padding(0, 8, 0, 0) };
            lblResultat = new Label { AutoSize = true, Font = new Font(Font.FontFamily, 10f, FontStyle.Bold), Margin = new Padding(0, 8, 12, 0) };
            btnRapport = new Button { Text = "Ouvrir le rapport", AutoSize = true, Enabled = false };
            btnRapport.Click += (s, e) => Ouvrir(rapport);
            btnJournal = new Button { Text = "Ouvrir le journal des copies", AutoSize = true, Enabled = false };
            btnJournal.Click += (s, e) => Ouvrir(journalCopies);
            btnSupprimer = new Button { Text = "Effacer le dossier Migration", AutoSize = true, Enabled = false, ForeColor = Brique };
            btnSupprimer.Click += (s, e) => SupprimerMigration();
            ligneRes.Controls.Add(lblResultat); ligneRes.Controls.Add(btnRapport); ligneRes.Controls.Add(btnJournal); ligneRes.Controls.Add(btnSupprimer);
            racine.Controls.Add(ligneRes);
        }

        class Lecteur
        {
            public char Lettre; public string Texte;
            public override string ToString() { return Texte; }
        }

        // ------------------------------------------------------------------ détection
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
            bool nouveauProbable = branche || etat.WindowsRecent;
            if (branche)
            {
                Poste("Nouveau poste", Vert, string.Format("Ancien SSD trouvé sur {0}:\\{1}. {2}{3}", etat.Source,
                    etat.Profil.Length > 0 ? " (profil « " + etat.Profil + " »)" : "",
                    etat.Axisante ? "Axisanté présent." : "Pas d'Axisanté.",
                    etat.ExportTrouve ? "" : " Pas de dossier Migration : logiciels, Wi-Fi et imprimantes indisponibles."));
            }
            else if (etat.ExportLocal)
                Poste("Ancien poste", Vert, "L'export a déjà été fait dans C:\\Migration. Vous pouvez éteindre ce PC et changer le disque.");
            else if (etat.WindowsRecent)
                Poste("Probablement le nouveau poste", Ocre, "Windows a été installé il y a moins de 7 jours. Branchez l'ancien SSD en USB puis cliquez sur Actualiser.");
            else
                Poste("Ancien poste probable", Vert, "Aucun export ni ancien SSD trouvé. Sur l'ancien poste, cliquez sur « Exporter cet ancien poste ».");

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
            btnExporter.Text = nouveauProbable ? "Exporter (ancien poste seulement)" : "Exporter cet ancien poste";
            btnExporter.Font = new Font(Font, nouveauProbable ? FontStyle.Regular : FontStyle.Bold);
            MajBoutonRestaurer();
        }

        void Poste(string titre, Color couleur, string detail)
        {
            lblPoste.Text = "Poste détecté : " + titre;
            lblPoste.ForeColor = couleur;
            lblDetail.Text = detail;
        }

        void MajBoutonRestaurer()
        {
            var actives = cases.Where(c => c.Enabled).ToList();
            int cochees = actives.Count(c => c.Checked);
            btnRestaurer.Enabled = processus == null && etat != null && etat.Source != '\0' && cochees > 0;
            btnRestaurer.Text = cochees == actives.Count ? "Tout restaurer" : "Lancer les étapes cochées";
        }

        // ------------------------------------------------------------------ actions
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
            if ((etat.Source != '\0' || etat.WindowsRecent) &&
                MessageBox.Show(this, "Ce poste semble être le NOUVEAU poste. L'export se fait sur l'ANCIEN poste.\n\nExporter quand même ?",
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
            bool restauration = script.StartsWith("2-");
            if (restauration) args += " -Resultat '" + fichierResultat.Replace("'", "''") + "'";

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
            lblResultat.Text = ""; btnRapport.Enabled = btnJournal.Enabled = btnSupprimer.Enabled = false;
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
            Verrouiller(false);

            var lignesKo = new List<string>();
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
                }
            }
            try { Directory.Delete(dossierTemp, true); } catch { }

            lblEtape.Text = "Terminé.";
            if (code == 0) Resultat("✔ Terminé sans erreur", Vert);
            else if (code == 2) Resultat("⚠ Terminé : " + lignesKo.Count + " point(s) à reprendre (voir le rapport)", Ocre);
            else Resultat("✖ Arrêté sur une erreur" + (lignesKo.Count > 0 ? " : " + lignesKo.Last() : ""), Brique);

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

        void Resultat(string texte, Color couleur) { lblResultat.Text = texte; lblResultat.ForeColor = couleur; }

        void Verrouiller(bool occupe)
        {
            cmbSource.Enabled = btnActualiser.Enabled = btnExporter.Enabled = !occupe;
            UseWaitCursor = occupe;
            if (occupe) { foreach (var c in cases) c.Enabled = false; btnRestaurer.Enabled = false; }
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
            Actualiser(etat.Source);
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
