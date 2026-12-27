<#
.SYNOPSIS
    Mix CD & USB Builder - Put songs in your order, number them 01, 02... and copy them to a USB stick or folder.

.DESCRIPTION
    PowerShell/WPF tool for putting songs in order, numbering them and copying them to a USB stick or folder.

    Reads the tags of the music in the folders you pick (MP3, M4A, FLAC, WMA, WAV and OGG). You pick songs on
    the left and build your mix on the right, in the order you want; each song gets a number and the bar shows
    how much of the USB stick (or folder's drive) the mix fills, with the audio CD time beside it. Copy puts the
    songs on the stick or in the folder named "01 - Artist - Title.mp3" and so on, so every car stereo and
    player plays them in your order, and writes an .m3u8 playlist beside them. Mixes can be saved and opened,
    and playlists brought in. Your music files are only read, never changed.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Mix CD & USB Builder v<version>\" release folders, their zips and
                                        "Mix CD & USB Builder.lnk", made by Build.cmd (no exe)
    Settings and the mix you're working on: %APPDATA%\Mix CD & USB Builder
    What was read from your music (a cache): %LOCALAPPDATA%\Mix CD & USB Builder

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Mix CD & USB Builder v<version>".
$script:AppName     = 'Mix CD & USB Builder'
$script:AppVersion  = '1.03'
$script:Description = 'PowerShell/WPF tool for putting songs in order, numbering them and copying them to a USB stick or folder'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Mix-CD-USB-Builder'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Mix-CD-USB-Builder'   # taskbar ID; the shortcut made by New-MixCDUSBBuilderShortcut.ps1 uses the same one

# The app's one colour, fixed at build time (no colour setting in the app). Change it here only;
# the light and dark shades are worked out from it. tools\Make-Icon.ps1 reads it to draw the icon.
$script:AccentColour = '#1E40AF'   # Ultramarine (chosen at build time; no colour setting in the app)
$script:FillColour   = '#1E40AF'   # behind white text: 8.7:1, easy to read

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Mix CD & USB Builder v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own). MCB_DATA_DIR overrides it (for tests). #>
    if ($env:MCB_DATA_DIR) { return $env:MCB_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:LocalDir     = if ($env:MCB_DATA_DIR) { Join-Path $env:MCB_DATA_DIR 'Local' } else { Join-Path $env:LOCALAPPDATA $script:AppName }
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:CurrentPath  = Join-Path $script:DataDir 'current-mix.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
$script:CachePath    = Join-Path $script:LocalDir 'music-cache.txt'
foreach ($d in $script:DataDir, $script:LocalDir) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

# Folder picker: when this tool needs the user to choose a folder, use
#   $dlg = New-Object HomeTools.FolderDialog; $dlg.Description = '...'; if ($dlg.ShowDialog() -eq 'OK') { $dlg.SelectedPath }
# (Windows' own Explorer-style box), never System.Windows.Forms.FolderBrowserDialog.
# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}

# ---------------------------------------------------------------------------
#  The engine (C#, so reading a big music folder and copying run in the background
#  and the window stays responsive): reading tags, the scan cache, the copy names,
#  playlists and mix files, and the copy itself. tools\Test-Engine.ps1 loads this
#  same text to test it.
# ---------------------------------------------------------------------------
$script:EngineSource = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Xml;

namespace MixCd {

    /// <summary>Text helpers: folding for search, clock times and sizes.</summary>
    public static class Text {
        /// <summary>Lower case, no accents or punctuation, "&" as "and", single spaces.</summary>
        public static string Fold(string s) {
            if (string.IsNullOrEmpty(s)) return "";
            string d = s.ToLowerInvariant().Replace("&", " and ").Normalize(NormalizationForm.FormD);
            StringBuilder sb = new StringBuilder(d.Length);
            foreach (char c in d) {
                if (CharUnicodeInfo.GetUnicodeCategory(c) == UnicodeCategory.NonSpacingMark) continue;
                if (c == '\'' || c == '\u2019' || c == '`' || c == '.') continue;
                sb.Append(char.IsLetterOrDigit(c) ? c : ' ');
            }
            return Regex.Replace(sb.ToString(), @"\s+", " ").Trim();
        }
        public static string Clock(double s) {
            if (s <= 0 || double.IsNaN(s)) return "";
            TimeSpan t = TimeSpan.FromSeconds(Math.Round(s));
            return t.TotalHours >= 1 ? string.Format("{0}:{1:00}:{2:00}", (int)t.TotalHours, t.Minutes, t.Seconds) : string.Format("{0}:{1:00}", t.Minutes, t.Seconds);
        }
        /// <summary>A clock time that is never blank: 0:00 for nothing.</summary>
        public static string Clock0(double s) { string c = Clock(s); return c.Length > 0 ? c : "0:00"; }
        public static string Size(long b) {
            if (b < 0) b = 0;
            if (b < 1000L * 1024) return string.Format(CultureInfo.CurrentCulture, "{0:N0} KB", Math.Ceiling(b / 1024.0));
            if (b < 1000L * 1024 * 1024) return string.Format(CultureInfo.CurrentCulture, "{0:N0} MB", b / 1048576.0);
            return string.Format(CultureInfo.CurrentCulture, "{0:N1} GB", b / 1073741824.0);
        }
    }

    /// <summary>One music file.</summary>
    public class Track : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        bool inMix;
        public string Path { get; set; }
        public long Size { get; set; }
        public long Ticks { get; set; }
        public string Artist { get; set; }
        public string Title { get; set; }
        public string Album { get; set; }
        public double Seconds { get; set; }
        public bool FromTags { get; set; }
        internal string Search = "";
        public Track() { Path = ""; Artist = ""; Title = ""; Album = ""; }
        public string Display { get { return Title.Length > 0 ? Title : System.IO.Path.GetFileNameWithoutExtension(Path); } }
        public string ArtistTitle { get { return Artist.Length > 0 ? Artist + " - " + Display : Display; } }
        public string Length { get { return Text.Clock(Seconds); } }
        public string SizeText { get { return Text.Size(Size); } }
        public string FileName { get { return System.IO.Path.GetFileName(Path); } }
        public string Type { get { return System.IO.Path.GetExtension(Path).TrimStart('.').ToUpperInvariant(); } }
        public bool InMix { get { return inMix; } set { if (inMix != value) { inMix = value; Changed("InMix"); Changed("InMixMark"); } } }
        public string InMixMark { get { return inMix ? "\u2713" : ""; } }
        void Changed(string n) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }
        public bool Matches(string[] words) { foreach (string w in words) if (Search.IndexOf(w, StringComparison.Ordinal) < 0) return false; return true; }

        static readonly Regex TrackNo = new Regex(@"^\s*(?:\d{1,3}|[A-D]\d{1,2})(?:\s*[-._)]\s*|\s+)(?=\S)", RegexOptions.CultureInvariant);
        /// <summary>Fills in the artist and title from an "Artist - Title" file name when the tags have none (never guessed from folder names), and the search text.</summary>
        public void Work() {
            if (Title.Length == 0 || Artist.Length == 0) {
                string name = System.IO.Path.GetFileNameWithoutExtension(Path);
                name = TrackNo.Replace(name, "").Trim();
                string[] bits = Regex.Split(name, @"\s+[-\u2013\u2014]\s+");
                string a = "", t = name;
                if (bits.Length >= 2) { a = bits[0].Trim(); t = string.Join(" - ", bits, 1, bits.Length - 1).Trim(); }
                if (Artist.Length == 0) Artist = a;
                if (Title.Length == 0) Title = t;
            }
            Search = Text.Fold(Artist + " " + Title + " " + Album + " " + System.IO.Path.GetFileName(Path));
        }
    }

    /// <summary>One song in the mix: its number and the name it gets when copied.</summary>
    public class MixItem : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        string number = "", copyName = ""; bool missing;
        public Track Track { get; private set; }
        public MixItem(Track t) { Track = t; }
        public string Number { get { return number; } set { if (number != value) { number = value; Changed("Number"); } } }
        public string CopyName { get { return copyName; } set { if (copyName != value) { copyName = value; Changed("CopyName"); Changed("Tip"); } } }
        public bool Missing { get { return missing; } set { if (missing != value) { missing = value; Changed("Missing"); Changed("SubLine"); } } }
        public string Title { get { return Track.Display; } }
        public string SubLine { get { return missing ? "File not found: " + Track.Path : (Track.Artist.Length > 0 ? Track.Artist : "(no artist)"); } }
        public string Length { get { return Track.Length; } }
        public string Tip { get { return "Copied as: " + copyName + "\n" + Track.Path; } }
        void Changed(string n) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }
    }

    /// <summary>The names the songs get when copied: "01 - Artist - Title.mp3" and the like.</summary>
    public static class Names {
        static readonly Regex Reserved = new Regex(@"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\..*)?$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        static readonly Regex LeadingNumber = new Regex(@"^\s*(?:\d{1,3}|[A-D]\d{1,2})(?:\s*[-._)]\s*|\s+)(?=\S)", RegexOptions.CultureInvariant);
        public const int MaxName = 150;

        /// <summary>Text made safe for a file name: the characters Windows (and FAT32 sticks) refuse are replaced.</summary>
        public static string Clean(string s) {
            if (string.IsNullOrEmpty(s)) return "";
            StringBuilder b = new StringBuilder(s.Length);
            foreach (char c in s) {
                if (c < 32) { b.Append(' '); continue; }
                switch (c) {
                    case '"': b.Append('\''); break;
                    case ':': b.Append(" - "); break;
                    case '/': case '\\': case '|': b.Append('-'); break;
                    case '<': case '>': case '*': case '?': break;
                    default: b.Append(c); break;
                }
            }
            string r = Regex.Replace(b.ToString(), @"\s+", " ").Trim();
            r = Regex.Replace(r, @"(?:\s-){2,}\s", " - ");
            r = r.TrimEnd('.', ' ').TrimStart(' ');
            if (Reserved.IsMatch(r)) r = "_" + r;
            return r;
        }

        /// <summary>How many digits the numbers have: 2 for up to 99 songs, then 3 (4 past 999).</summary>
        public static int Digits(int count) { return count < 100 ? 2 : count < 1000 ? 3 : 4; }

        /// <summary>A file name without an old track number at the start ("03 - Song" -> "Song").</summary>
        public static string StripNumber(string name) {
            string r = LeadingNumber.Replace(name ?? "", "").Trim();
            return r.Length > 0 ? r : (name ?? "").Trim();
        }

        /// <summary>The copy name. Pattern: "artist-title" (01 - Artist - Title), "title" (01 - Title) or "original" (01 - file name).</summary>
        public static string CopyName(string pattern, int index, int digits, Track t) {
            string num = index.ToString(new string('0', Math.Max(1, digits)), CultureInfo.InvariantCulture);
            string ext = System.IO.Path.GetExtension(t.Path).ToLowerInvariant();
            string body;
            if (pattern == "original") body = Clean(StripNumber(System.IO.Path.GetFileNameWithoutExtension(t.Path)));
            else {
                string title = Clean(t.Display), artist = Clean(t.Artist);
                body = pattern == "title" || artist.Length == 0 ? title : artist + " - " + title;
            }
            if (body.Length == 0) body = "Track";
            if (body.Length > MaxName) body = body.Substring(0, MaxName).TrimEnd('.', ' ', '-');
            return num + " - " + body + ext;
        }

        /// <summary>Numbers the mix and works out every copy name.</summary>
        public static void Assign(IList<MixItem> items, string pattern) {
            int digits = Digits(items.Count);
            for (int i = 0; i < items.Count; i++) {
                items[i].Number = (i + 1).ToString(new string('0', digits), CultureInfo.InvariantCulture);
                items[i].CopyName = CopyName(pattern, i + 1, digits, items[i].Track);
            }
        }
    }

    /// <summary>Reads playlists (M3U, M3U8, PLS, WPL) and the app's own mix files; writes M3U8 and mix files.</summary>
    public static class Playlists {
        public static readonly string[] Kinds = { ".m3u", ".m3u8", ".pls", ".wpl", ".json" };

        static string ReadText(string path) {
            byte[] b = File.ReadAllBytes(path);
            if (b.Length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) return Encoding.UTF8.GetString(b, 3, b.Length - 3);
            if (b.Length >= 2 && b[0] == 0xFF && b[1] == 0xFE) return Encoding.Unicode.GetString(b, 2, b.Length - 2);
            try { return new UTF8Encoding(false, true).GetString(b); }
            catch (DecoderFallbackException) { return Encoding.Default.GetString(b); }   // an old ANSI .m3u
        }

        /// <summary>A playlist line as a full path: file:/// addresses and paths relative to the playlist. Web addresses give "".</summary>
        public static string Resolve(string entry, string baseDir) {
            string e = (entry ?? "").Trim().Trim('"');
            if (e.Length == 0) return "";
            try {
                if (e.StartsWith("file:", StringComparison.OrdinalIgnoreCase)) return new Uri(e).LocalPath;
                if (Regex.IsMatch(e, @"^[a-z][a-z0-9+.-]+://", RegexOptions.IgnoreCase)) return "";
                e = e.Replace('/', '\\');
                if (!System.IO.Path.IsPathRooted(e)) e = System.IO.Path.Combine(baseDir, e);
                else if (e.StartsWith("\\") && !e.StartsWith("\\\\")) e = System.IO.Path.GetPathRoot(baseDir).TrimEnd('\\') + e;
                return System.IO.Path.GetFullPath(e);
            } catch (Exception) { return ""; }
        }

        /// <summary>The files a playlist or mix file lists, in order. Name is the mix name, if the file has one.</summary>
        public static List<string> Read(string path, out string name) {
            name = "";
            string ext = System.IO.Path.GetExtension(path).ToLowerInvariant();
            string dir = System.IO.Path.GetDirectoryName(System.IO.Path.GetFullPath(path));
            List<string> list = new List<string>();
            if (ext == ".json") {
                JavaScriptSerializer js = new JavaScriptSerializer();
                Dictionary<string, object> root = js.DeserializeObject(ReadText(path)) as Dictionary<string, object>;
                if (root == null) return list;
                object n; if (root.TryGetValue("Name", out n) && n != null) name = n.ToString();
                object songs;
                if (root.TryGetValue("Songs", out songs) && songs is object[]) {
                    foreach (object s in (object[])songs) {
                        Dictionary<string, object> d = s as Dictionary<string, object>;
                        object p = null;
                        if (d != null && d.TryGetValue("Path", out p) && p != null) { string f = Resolve(p.ToString(), dir); if (f.Length > 0) list.Add(f); }
                        else if (s is string) { string f = Resolve((string)s, dir); if (f.Length > 0) list.Add(f); }
                    }
                }
                return list;
            }
            if (ext == ".wpl") {
                XmlReaderSettings xs = new XmlReaderSettings { DtdProcessing = DtdProcessing.Ignore, XmlResolver = null };
                XmlDocument x = new XmlDocument { XmlResolver = null };
                using (StringReader sr = new StringReader(ReadText(path))) using (XmlReader xr = XmlReader.Create(sr, xs)) x.Load(xr);
                XmlNode t = x.SelectSingleNode("//head/title");
                if (t != null) name = t.InnerText.Trim();
                foreach (XmlNode m in x.SelectNodes("//media")) {
                    XmlAttribute src = m.Attributes == null ? null : m.Attributes["src"];
                    if (src == null) continue;
                    string f = Resolve(src.Value, dir); if (f.Length > 0) list.Add(f);
                }
                return list;
            }
            string text = ReadText(path);
            foreach (string raw in text.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)) {
                string line = raw.Trim();
                if (line.Length == 0) continue;
                if (ext == ".pls") {
                    Match m = Regex.Match(line, @"^File\d+\s*=\s*(.+)$", RegexOptions.IgnoreCase);
                    if (m.Success) { string f = Resolve(m.Groups[1].Value, dir); if (f.Length > 0) list.Add(f); }
                    continue;
                }
                if (line.StartsWith("#")) {
                    if (line.StartsWith("#PLAYLIST:", StringComparison.OrdinalIgnoreCase)) name = line.Substring(10).Trim();
                    continue;
                }
                string g = Resolve(line, dir); if (g.Length > 0) list.Add(g);
            }
            return list;
        }

        /// <summary>An M3U8 playlist. NamesOnly: the copy names (for the playlist beside the copied songs); else full paths.</summary>
        public static string M3u8(IList<MixItem> items, string title, bool namesOnly) {
            StringBuilder b = new StringBuilder();
            b.Append("#EXTM3U\r\n");
            if (!string.IsNullOrEmpty(title)) b.Append("#PLAYLIST:").Append(title.Replace("\r", " ").Replace("\n", " ")).Append("\r\n");
            foreach (MixItem it in items) {
                Track t = it.Track;
                b.Append("#EXTINF:").Append(t.Seconds > 0 ? ((int)Math.Round(t.Seconds)).ToString(CultureInfo.InvariantCulture) : "-1").Append(',').Append(t.ArtistTitle.Replace("\r", " ").Replace("\n", " ")).Append("\r\n");
                b.Append(namesOnly ? it.CopyName : t.Path).Append("\r\n");
            }
            return b.ToString();
        }

        /// <summary>The app's own mix file: the name and, for each song, its path (and what it is, for reading).</summary>
        public static string MixJson(IList<MixItem> items, string name) {
            List<object> songs = new List<object>();
            foreach (MixItem it in items) {
                Track t = it.Track;
                songs.Add(new Dictionary<string, object> { { "Path", t.Path }, { "Artist", t.Artist }, { "Title", t.Display }, { "Seconds", Math.Round(t.Seconds, 1) } });
            }
            Dictionary<string, object> root = new Dictionary<string, object> { { "App", "Mix CD & USB Builder" }, { "Format", 1 }, { "Name", name ?? "" }, { "Songs", songs } };
            return new JavaScriptSerializer().Serialize(root);
        }
    }

    /// <summary>Reads tags with Windows' own property system (MP3, M4A, FLAC, WMA, WAV), plus a small Ogg Vorbis/Opus reader.</summary>
    public static class Tags {
        [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IPropertyStore {
            [PreserveSig] int GetCount(out uint count);
            [PreserveSig] int GetAt(uint index, out PropKey key);
            [PreserveSig] int GetValue(ref PropKey key, out PropVariant value);
            [PreserveSig] int SetValue(ref PropKey key, ref PropVariant value);
            [PreserveSig] int Commit();
        }
        [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PropKey { public Guid Fmt; public uint Pid; public PropKey(string g, uint p) { Fmt = new Guid(g); Pid = p; } }
        [StructLayout(LayoutKind.Sequential)] struct PropVariant { public ushort Vt; ushort r1, r2, r3; public IntPtr P1; public IntPtr P2; }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr pbc, int flags, ref Guid riid, out IPropertyStore store);
        [DllImport("propsys.dll", CharSet = CharSet.Unicode)] static extern int PropVariantToStringAlloc(ref PropVariant pv, out IntPtr text);
        [DllImport("propsys.dll")] static extern int PropVariantToUInt64(ref PropVariant pv, out ulong value);
        [DllImport("propsys.dll")] static extern int PropVariantToUInt32(ref PropVariant pv, out uint value);
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);
        [DllImport("propsys.dll")] static extern uint PropVariantGetElementCount(ref PropVariant pv);
        [DllImport("propsys.dll", CharSet = CharSet.Unicode)] static extern int PropVariantGetStringElem(ref PropVariant pv, uint i, out IntPtr text);
        const string Music = "56A3372E-CE9C-11D2-9F0E-006097C686F6";
        static PropKey KTitle = new PropKey("F29F85E0-4FF9-1068-AB91-08002B27B3D9", 2);
        static PropKey KArtist = new PropKey(Music, 2);
        static PropKey KAlbum = new PropKey(Music, 4);
        static PropKey KAlbumArtist = new PropKey(Music, 13);
        static PropKey KAuthor = new PropKey("F29F85E0-4FF9-1068-AB91-08002B27B3D9", 4);   // what some WMA files keep the artist in
        static PropKey KDuration = new PropKey("64440490-4C8B-11D1-8B70-080036B11A03", 3);

        public static readonly string[] Extensions = { ".mp3", ".m4a", ".flac", ".wma", ".wav", ".ogg" };
        public static bool IsMusic(string path) { return Array.IndexOf(Extensions, System.IO.Path.GetExtension(path ?? "").ToLowerInvariant()) >= 0; }

        public static Track Read(FileInfo fi) {
            Track t = new Track();
            t.Path = fi.FullName; t.Size = fi.Length; t.Ticks = fi.LastWriteTimeUtc.Ticks;
            try { ReadShell(t); } catch (Exception) { /* deliberate: no shell details, so the readers below and the file name fill in */ }
            if (fi.Extension.Equals(".ogg", StringComparison.OrdinalIgnoreCase) && (t.Title.Length == 0 || t.Seconds <= 0)) {
                try { ReadOgg(t); } catch (Exception) { /* deliberate: not a readable Ogg file; the file name fills in */ }
            }
            if (fi.Extension.Equals(".wav", StringComparison.OrdinalIgnoreCase) && (t.Title.Length == 0 || t.Artist.Length == 0)) {
                try { ReadWavInfo(t); } catch (Exception) { /* deliberate: no WAV INFO tags; the file name fills in */ }
            }
            t.FromTags = t.Title.Length > 0;
            t.Work();
            return t;
        }

        /// <summary>WAV: the RIFF LIST INFO chunk (INAM title, IART artist, IPRD album), which Windows does not always show.</summary>
        public static void ReadWavInfo(Track t) {
            using (FileStream fs = new FileStream(t.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            using (BinaryReader r = new BinaryReader(fs)) {
                if (fs.Length < 12 || Encoding.ASCII.GetString(r.ReadBytes(4)) != "RIFF") return;
                r.ReadUInt32();
                if (Encoding.ASCII.GetString(r.ReadBytes(4)) != "WAVE") return;
                while (fs.Position + 8 <= fs.Length) {
                    string id = Encoding.ASCII.GetString(r.ReadBytes(4));
                    long size = r.ReadUInt32();
                    long next = fs.Position + size + (size & 1);
                    if (id == "LIST" && size >= 4 && size < 1048576 && Encoding.ASCII.GetString(r.ReadBytes(4)) == "INFO") {
                        long end = fs.Position - 4 + size;
                        while (fs.Position + 8 <= end) {
                            string k = Encoding.ASCII.GetString(r.ReadBytes(4));
                            int len = (int)r.ReadUInt32();
                            if (len < 0 || fs.Position + len > end) break;
                            string v = Encoding.UTF8.GetString(r.ReadBytes(len)).TrimEnd(new char[] { (char)0, (char)32 });
                            if (len % 2 == 1) r.ReadByte();
                            if (k == "INAM" && t.Title.Length == 0) t.Title = v;
                            else if (k == "IART" && t.Artist.Length == 0) t.Artist = v;
                            else if (k == "IPRD" && t.Album.Length == 0) t.Album = v;
                        }
                        return;
                    }
                    if (next > fs.Length) return;
                    fs.Position = next;
                }
            }
        }

        /// <summary>A song that isn't there (a playlist entry whose file has gone): only its path.</summary>
        public static Track Missing(string path) { Track t = new Track(); t.Path = path; t.Work(); return t; }

        static void ReadShell(Track t) {
            Guid iid = typeof(IPropertyStore).GUID;
            IPropertyStore store;
            if (SHGetPropertyStoreFromParsingName(t.Path, IntPtr.Zero, 0, ref iid, out store) != 0 || store == null) {
                if (SHGetPropertyStoreFromParsingName(t.Path, IntPtr.Zero, 0x40, ref iid, out store) != 0 || store == null) return;   // best effort
            }
            try {
                t.Title = Get(store, KTitle);
                t.Artist = Get(store, KArtist);
                if (t.Artist.Length == 0) t.Artist = Get(store, KAlbumArtist);
                if (t.Artist.Length == 0) t.Artist = Get(store, KAuthor);
                t.Album = Get(store, KAlbum);
                ulong d = Number(store, KDuration);
                if (d > 0) t.Seconds = d / 10000000.0;
            } finally { Marshal.ReleaseComObject(store); }
        }

        static string Get(IPropertyStore s, PropKey k) {
            PropVariant v;
            if (s.GetValue(ref k, out v) < 0) return "";   // WMA answers with a success code that isn't 0
            try {
                if (v.Vt == 0) return "";
                List<string> parts = new List<string>();
                IntPtr p;
                if ((v.Vt & 0x1000) != 0) {
                    // A list (such as several artists): each one, as some files (WMA) keep them in a form the plain call refuses.
                    uint n = PropVariantGetElementCount(ref v);
                    for (uint i = 0; i < n; i++) {
                        if (PropVariantGetStringElem(ref v, i, out p) == 0 && p != IntPtr.Zero) { parts.Add(Marshal.PtrToStringUni(p) ?? ""); Marshal.FreeCoTaskMem(p); }
                    }
                } else if (PropVariantToStringAlloc(ref v, out p) == 0 && p != IntPtr.Zero) { parts.Add(Marshal.PtrToStringUni(p) ?? ""); Marshal.FreeCoTaskMem(p); }
                // The same name twice ("Kite Theory; Kite Theory") once.
                List<string> seen = new List<string>();
                foreach (string part in parts) foreach (string bit in part.Split(new string[] { "; " }, StringSplitOptions.None)) {
                    string b = bit.Trim();
                    if (b.Length > 0 && !seen.Any(x => string.Equals(x, b, StringComparison.CurrentCultureIgnoreCase))) seen.Add(b);
                }
                return string.Join("; ", seen);
            } finally { PropVariantClear(ref v); }
        }

        static ulong Number(IPropertyStore s, PropKey k) {
            PropVariant v;
            if (s.GetValue(ref k, out v) < 0) return 0;
            try {
                if (v.Vt == 0) return 0;
                ulong n;
                if (PropVariantToUInt64(ref v, out n) == 0) return n;
                uint m;
                if (PropVariantToUInt32(ref v, out m) == 0) return m;
                return 0;
            } finally { PropVariantClear(ref v); }
        }

        /// <summary>Ogg Vorbis and Opus: the comment header (TITLE=, ARTIST=, ALBUM=) and the length from the last page.</summary>
        public static void ReadOgg(Track t) {
            using (FileStream fs = new FileStream(t.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) {
                byte[] head = new byte[(int)Math.Min(fs.Length, 512 * 1024)];
                int got = 0; while (got < head.Length) { int n = fs.Read(head, got, head.Length - got); if (n <= 0) break; got += n; }
                List<byte[]> packets = new List<byte[]>();
                MemoryStream cur = new MemoryStream();
                int pos = 0;
                while (pos + 27 <= got && packets.Count < 2) {
                    if (head[pos] != 'O' || head[pos + 1] != 'g' || head[pos + 2] != 'g' || head[pos + 3] != 'S') break;
                    int segs = head[pos + 26];
                    int data = pos + 27 + segs;
                    if (data > got) break;
                    for (int i = 0; i < segs && packets.Count < 2; i++) {
                        int len = head[pos + 27 + i];
                        if (data + len > got) { pos = got; break; }
                        cur.Write(head, data, len); data += len;
                        if (len < 255) { packets.Add(cur.ToArray()); cur = new MemoryStream(); }
                    }
                    int total = 0; for (int i = 0; i < segs; i++) total += head[pos + 27 + i];
                    pos = pos + 27 + segs + total;
                }
                if (packets.Count < 2) return;
                bool opus = Starts(packets[0], 0, "OpusHead");
                double rate = opus ? 48000 : (packets[0].Length >= 16 ? BitConverter.ToUInt32(packets[0], 12) : 0);
                int preskip = opus && packets[0].Length >= 12 ? BitConverter.ToUInt16(packets[0], 10) : 0;
                byte[] c = packets[1];
                int at = opus ? 8 : 7;
                if (!(opus ? Starts(c, 0, "OpusTags") : (c.Length > 7 && c[0] == 3 && Starts(c, 1, "vorbis")))) return;
                int vendor = (int)BitConverter.ToUInt32(c, at); at += 4 + vendor;
                int count = (int)BitConverter.ToUInt32(c, at); at += 4;
                for (int i = 0; i < count && at + 4 <= c.Length; i++) {
                    int len = (int)BitConverter.ToUInt32(c, at); at += 4;
                    if (len < 0 || at + len > c.Length) break;
                    string kv = Encoding.UTF8.GetString(c, at, len); at += len;
                    int eq = kv.IndexOf('='); if (eq <= 0) continue;
                    string key = kv.Substring(0, eq).ToUpperInvariant(), val = kv.Substring(eq + 1).Trim();
                    if (key == "TITLE" && t.Title.Length == 0) t.Title = val;
                    else if (key == "ARTIST" && t.Artist.Length == 0) t.Artist = val;
                    else if (key == "ALBUM" && t.Album.Length == 0) t.Album = val;
                }
                if (t.Seconds <= 0 && rate > 0) {
                    int tail = (int)Math.Min(fs.Length, 128 * 1024);
                    byte[] end = new byte[tail];
                    fs.Seek(-tail, SeekOrigin.End);
                    int e = 0; while (e < tail) { int n = fs.Read(end, e, tail - e); if (n <= 0) break; e += n; }
                    for (int i = e - 27; i >= 0; i--) {
                        if (end[i] == 'O' && end[i + 1] == 'g' && end[i + 2] == 'g' && end[i + 3] == 'S') {
                            long granule = BitConverter.ToInt64(end, i + 6);
                            if (granule > 0) t.Seconds = (granule - preskip) / rate;
                            break;
                        }
                    }
                }
            }
        }
        static bool Starts(byte[] b, int at, string s) {
            if (b.Length < at + s.Length) return false;
            for (int i = 0; i < s.Length; i++) if (b[at + i] != s[i]) return false;
            return true;
        }
    }

    /// <summary>What was read last time, so a rescan only reads new and changed files.</summary>
    public static class Cache {
        static string Clean(string s) { return (s ?? "").Replace('\t', ' ').Replace('\r', ' ').Replace('\n', ' '); }
        public static Dictionary<string, Track> Load(string path) {
            Dictionary<string, Track> d = new Dictionary<string, Track>(StringComparer.OrdinalIgnoreCase);
            if (!File.Exists(path)) return d;
            foreach (string line in File.ReadLines(path, Encoding.UTF8)) {
                string[] f = line.Split('\t');
                if (f.Length < 8 || f[0] == "#") continue;
                try {
                    Track t = new Track();
                    t.Path = f[0]; t.Size = long.Parse(f[1], CultureInfo.InvariantCulture); t.Ticks = long.Parse(f[2], CultureInfo.InvariantCulture);
                    t.Seconds = double.Parse(f[3], CultureInfo.InvariantCulture);
                    t.Artist = f[4]; t.Title = f[5]; t.Album = f[6]; t.FromTags = f[7] == "1";
                    t.Work();
                    d[t.Path] = t;
                } catch (Exception) { /* deliberate: a damaged cache line is skipped and that file is read again */ }
            }
            return d;
        }
        public static void Save(string path, IEnumerable<Track> tracks) {
            string tmp = path + ".tmp";
            using (StreamWriter w = new StreamWriter(tmp, false, new UTF8Encoding(false))) {
                w.WriteLine("#\tMix CD & USB Builder: what was read from your music (a cache; safe to delete)\t\t\t\t\t\t");
                foreach (Track t in tracks) {
                    w.WriteLine(string.Join("\t", new string[] { Clean(t.Path), t.Size.ToString(CultureInfo.InvariantCulture), t.Ticks.ToString(CultureInfo.InvariantCulture),
                        t.Seconds.ToString("0.###", CultureInfo.InvariantCulture),
                        Clean(t.FromTags ? t.Artist : ""), Clean(t.FromTags ? t.Title : ""), Clean(t.Album), t.FromTags ? "1" : "0" }));
                }
            }
            if (File.Exists(path)) File.Delete(path);
            File.Move(tmp, path);
        }
        public static List<Track> Pick(Dictionary<string, Track> cache, string[] folders) { return cache.Values.Where(t => Under(t.Path, folders)).ToList(); }
        public static bool Under(string path, IEnumerable<string> folders) {
            foreach (string f in folders) {
                string root = f.TrimEnd('\\') + "\\";
                if (path.StartsWith(root, StringComparison.OrdinalIgnoreCase)) return true;
            }
            return false;
        }
    }

    /// <summary>Reads the music folders in the background: new and changed files are read, the rest come from the cache.</summary>
    public class ScanJob {
        public string[] Folders = new string[0];
        public string CachePath = "";
        public volatile int Total, Done, Fresh;
        public volatile bool Cancel, Finished, Listing = true;
        public volatile string Error = "";
        public List<Track> Result;
        public DateTime Started = DateTime.Now;

        public void Start() {
            Thread t = new Thread(Run);
            t.IsBackground = true;
            t.SetApartmentState(ApartmentState.MTA);
            t.Start();
        }

        public static void Walk(string dir, List<FileInfo> files, Func<bool> cancelled) {
            Stack<DirectoryInfo> todo = new Stack<DirectoryInfo>();
            todo.Push(new DirectoryInfo(dir));
            while (todo.Count > 0 && !cancelled()) {
                DirectoryInfo d = todo.Pop();
                try {
                    foreach (FileInfo f in d.EnumerateFiles()) { if (Tags.IsMusic(f.Name)) files.Add(f); }
                    foreach (DirectoryInfo s in d.EnumerateDirectories()) {
                        if ((s.Attributes & FileAttributes.System) != 0 && (s.Attributes & FileAttributes.Hidden) != 0) continue;
                        if (s.Name.StartsWith("$")) continue;
                        todo.Push(s);
                    }
                } catch (Exception) { }   // a folder we may not open
            }
        }

        void Run() {
            try {
                Dictionary<string, Track> old = Cache.Load(CachePath);
                List<FileInfo> files = new List<FileInfo>();
                foreach (string f in Folders) { if (Directory.Exists(f)) Walk(f, files, () => Cancel); Total = files.Count; }
                Listing = false;
                Total = files.Count;
                Track[] got = new Track[files.Count];
                int done = 0, fresh = 0;
                Parallel.For(0, files.Count, new ParallelOptions { MaxDegreeOfParallelism = 4 }, (i, state) => {
                    if (Cancel) { state.Stop(); return; }
                    FileInfo fi = files[i];
                    Track t;
                    if (old.TryGetValue(fi.FullName, out t) && t.Size == fi.Length && t.Ticks == fi.LastWriteTimeUtc.Ticks) { t.Path = fi.FullName; got[i] = t; }
                    else { try { got[i] = Tags.Read(fi); } catch (Exception) { /* deliberate: a file that cannot be read is left out of the list */ } Interlocked.Increment(ref fresh); Fresh = fresh; }
                    Done = Interlocked.Increment(ref done);
                });
                if (Cancel) return;
                Result = got.Where(x => x != null).ToList();
                List<Track> keep = old.Values.Where(x => !Cache.Under(x.Path, Folders)).ToList();
                keep.AddRange(Result);
                try { Cache.Save(CachePath, keep); } catch (Exception e) { Error = "Couldn't save the cache: " + e.Message; }
            } catch (Exception e) { Error = e.Message; }
            finally { Finished = true; }
        }
    }

    /// <summary>All the music found, sorted by artist then title, and the search.</summary>
    public class Library {
        public List<Track> Tracks = new List<Track>();
        public void SetTracks(IEnumerable<Track> tracks) {
            Tracks = tracks.OrderBy(t => t.Artist, StringComparer.CurrentCultureIgnoreCase).ThenBy(t => t.Display, StringComparer.CurrentCultureIgnoreCase).ThenBy(t => t.Path, StringComparer.OrdinalIgnoreCase).ToList();
        }
        public List<Track> Filter(string search) {
            string[] words = Text.Fold(search).Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            if (words.Length == 0) return new List<Track>(Tracks);
            return Tracks.Where(t => t.Matches(words)).ToList();
        }
        public Dictionary<string, Track> ByPath() {
            Dictionary<string, Track> d = new Dictionary<string, Track>(StringComparer.OrdinalIgnoreCase);
            foreach (Track t in Tracks) d[t.Path] = t;
            return d;
        }
        /// <summary>Ticks the songs that are in the mix.</summary>
        public void MarkInMix(IEnumerable<MixItem> mix) {
            HashSet<string> paths = new HashSet<string>(mix.Select(m => m.Track.Path), StringComparer.OrdinalIgnoreCase);
            foreach (Track t in Tracks) t.InMix = paths.Contains(t.Path);
        }
    }

    /// <summary>Copies the mix in its order, one file at a time, in the background. Each file is written under a
    /// temporary name first and only then given its own name, so a stopped copy never leaves half a song.</summary>
    public class CopyJob {
        public List<string> Sources = new List<string>(), Targets = new List<string>();
        public List<bool> Skip = new List<bool>();
        public string Folder = "", PlaylistPath = "", PlaylistText = "";
        public long TotalBytes;
        long done;
        public long DoneBytes { get { return Interlocked.Read(ref done); } }
        public volatile int Index, Copied, Skipped;
        public volatile bool Cancel, Finished;
        public volatile string Current = "", Error = "";
        public List<string> Failed = new List<string>();
        public DateTime Started;
        public const string PartEnding = ".mcb-part";

        public void Add(string source, string target, bool skip) { Sources.Add(source); Targets.Add(target); Skip.Add(skip); }

        public void Start() {
            Started = DateTime.Now;
            TotalBytes = 0;
            for (int i = 0; i < Sources.Count; i++) if (!Skip[i]) { try { TotalBytes += new FileInfo(Sources[i]).Length; } catch (Exception) { /* best effort: a file that has gone counts as 0 bytes in the total */ } }
            Thread t = new Thread(Run);
            t.IsBackground = true;
            t.Start();
        }

        static void TryDelete(string p) { try { if (File.Exists(p)) File.Delete(p); } catch (Exception) { /* best effort: the part file may already be gone */ } }

        /// <summary>Runs the copy on this thread (Start runs it in the background).</summary>
        public void Run() {
            try {
                Directory.CreateDirectory(Folder);
                byte[] buf = new byte[1 << 20];
                for (int i = 0; i < Sources.Count && !Cancel; i++) {
                    Index = i;
                    if (Skip[i]) { Skipped++; continue; }
                    string src = Sources[i], dst = Targets[i], part = dst + PartEnding;
                    Current = System.IO.Path.GetFileName(dst);
                    try {
                        using (FileStream inp = new FileStream(src, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16, FileOptions.SequentialScan))
                        using (FileStream outp = new FileStream(part, FileMode.Create, FileAccess.Write, FileShare.None)) {
                            int n;
                            while ((n = inp.Read(buf, 0, buf.Length)) > 0) {
                                if (Cancel) break;
                                outp.Write(buf, 0, n);
                                Interlocked.Add(ref done, n);
                            }
                        }
                        if (Cancel) { TryDelete(part); break; }
                        if (File.Exists(dst)) { File.SetAttributes(dst, FileAttributes.Normal); File.Delete(dst); }   // only when Replace was chosen
                        File.Move(part, dst);
                        try { File.SetLastWriteTimeUtc(dst, File.GetLastWriteTimeUtc(src)); } catch (Exception) { /* best effort: the copy is fine, only its date is left as now */ }
                        Copied++;
                    } catch (Exception e) {
                        TryDelete(part);
                        lock (Failed) Failed.Add(System.IO.Path.GetFileName(dst) + ": " + e.Message);
                    }
                }
                if (!Cancel && PlaylistPath.Length > 0) {
                    try { File.WriteAllText(PlaylistPath, PlaylistText, new UTF8Encoding(false)); }
                    catch (Exception e) { Error = "The playlist couldn't be written: " + e.Message; }
                }
            } catch (Exception e) { Error = e.Message; }
            finally { Finished = true; }
        }
    }
}
'@
if (-not ('MixCd.Library' -as [type])) {
    Add-Type -TypeDefinition $script:EngineSource -ReferencedAssemblies System.Web.Extensions, System.Xml
}

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
$script:Dot = [string][char]0x00B7

function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look       = 'System'        # Light, Dark or System (the same as Windows)
        Folders    = @()             # the music folders; none until you pick them
        Pattern    = 'artist-title'  # copy names: artist-title (01 - Artist - Title), title (01 - Title), original (01 - file name)
        OwnFolder  = $true           # copy the mix into its own folder, named after the mix
        Playlist   = $true           # write an .m3u8 playlist beside the copied songs
        Target     = ''              # where to copy to last time (a drive such as F:\, or a folder)
        LastFolder = ''              # the folder picked with "A folder..."
        MixDir     = ''              # where mixes were saved or opened last
        LastScan   = ''
        Window     = ''              # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                switch ($p.Name) {
                    'Folders' { $s.Folders = @($p.Value | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                    { $_ -in 'OwnFolder', 'Playlist' } { $s[$p.Name] = [bool]$p.Value }
                    default { $s[$p.Name] = [string]$p.Value }
                }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    if ($s.Pattern -notin 'artist-title', 'title', 'original') { $s.Pattern = 'artist-title' }
    return $s
}

function Save-AppSetting {
    try {
        ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    } catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

function Get-Plural([int]$Count, [string]$One, [string]$Many) {
    if ($Count -eq 1) { return "1 $One" }
    return ('{0:N0} {1}' -f $Count, $Many)
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows, the default), used from the next start.
#  The colour is $script:AccentColour at the top; there is no colour setting.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # deliberate: the Windows light/dark setting cannot be read, so the light look
        }
    }
}
$script:Dark = Test-DarkLook
if ($env:MCB_LOOK -eq 'Dark') { $script:Dark = $true } elseif ($env:MCB_LOOK -eq 'Light') { $script:Dark = $false }   # only for tests and screenshots
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = '#93AAF7'; Select = (Get-Mix $script:AccentColour '#0E1119' 0.55); Hover = (Get-Mix $script:AccentColour '#0E1119' 0.2); Band = (Get-Mix $script:AccentColour '#0E1119' 0.07) }
} else {
    @{ Accent = $script:FillColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.22); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.07); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.035) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#0E1119'; Card = '#161B27'; Line = '#2A3244'; ScrollThumb = '#2A3244'; Ink = '#F1F3F8'; Soft = '#C3C9D6'; AccentInk = '#FFFFFF'
       Field = '#0B0E15'; Good = '#5CC79A'; Warn = '#E8A93E'; Bad = '#F07178'; BadFill = '#C2414A' }
} else {
    @{ Page = '#EEF1F9'; Card = '#FFFFFF'; Line = '#D3D9EA'; ScrollThumb = '#818797'; Ink = '#10131C'; Soft = '#4A5060'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1F7A4D'; Warn = '#9A5B00'; Bad = '#B3261E'; BadFill = '#B3261E' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:Palette['Fill'] = $script:FillColour   # buttons, ticks, number chips and the bar: white text on it stays readable in both looks
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('McbDwm' -as [type])) { Add-Type -Namespace '' -Name 'McbDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][McbDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Mix-CD-USB-Builder.ico'

# Shared styles: rounded buttons, slim scroll bars (as the Home Launcher's), text boxes, tick boxes,
# round choice buttons, drop-downs, list rows, menus, progress bars and the song table.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="4"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/><Setter Property="Foreground" Value="{Accent}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="2" Background="{Line}"/>
          <Border x:Name="PART_Indicator" CornerRadius="2" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="FillBar" TargetType="ProgressBar">
      <Setter Property="Height" Value="14"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/><Setter Property="Foreground" Value="{Fill}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="7" Background="{Field}" BorderBrush="{Line}" BorderThickness="1"/>
          <Border x:Name="PART_Indicator" CornerRadius="7" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBox"><Setter Property="Foreground" Value="{Ink}"/></Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="36"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="11,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Top" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,0,0,4"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
      <Style.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger></Style.Triggers>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{Soft}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="12,6"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Separator">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Separator"><Border Height="1" Background="{Line}" Margin="6,4"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="Heading" TargetType="TextBlock">
      <Setter Property="FontSize" Value="17"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="IconText" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Margin" Value="0,1,8,0"/>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="620" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgAlt" MinWidth="84" Visibility="Collapsed"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). -AltText adds a middle
       button; $script:MsgChoice then says which was clicked: 'yes', 'alt' or 'no'. #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText, [string]$AltText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo'); $alt = $w.FindName('MsgAlt')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    if ($AltText) { $alt.Content = $AltText; $alt.Visibility = 'Visible' }
    $script:MsgChoice = 'no'
    $yes.Add_Click({ $script:MsgChoice = 'yes'; [Windows.Window]::GetWindow($this).Close() })
    $alt.Add_Click({ $script:MsgChoice = 'alt'; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    if ($env:MCB_AUTO_ANSWER) { $script:MsgChoice = $env:MCB_AUTO_ANSWER; Write-AppLog "TEST message answered '$($env:MCB_AUTO_ANSWER)': $Text"; return ($script:MsgChoice -eq 'yes') }   # tests only
    [void]$w.ShowDialog()
    return ($script:MsgChoice -eq 'yes')
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="24" MaxWidth="620">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutWhat" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Mix-CD-USB-Builder.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = "$script:Description."
    $w.FindName('AboutWhat').Text         = 'Pick songs from your music folders, put them in the order you want, and it copies them to a USB stick or a folder numbered 01, 02 and so on, so every car stereo and player plays them in your order. The bar shows how much of the stick the mix fills, and the line under it whether it would fit on an audio CD or an MP3 CD.'
    $w.FindName('AboutData').Text         = "Your settings and the mix you're working on: $script:DataDir`nWhat was read from your music (a cache, safe to delete): $script:LocalDir`nYour music files are only read, never changed. Nothing is sent over the internet."
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  $script:Dot  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Mix CD & USB Builder makes a mix: you pick songs from your music, put them in the order you want, and it copies them to a USB stick (pen drive) or a folder with a number in front of each name: "01 - Artist - Title.mp3", "02 - ...".
Car stereos, TVs and most players play the files on a stick in name order, so the numbers make them play in your order. Your music files are only read, never changed, moved or deleted.
## First time
1. Click Music folders... and add the folders your music is in (Add folder... opens Windows' own folder picker). Remove folder takes one off the list; nothing on your PC is touched.
2. Click Scan my music. It reads every MP3, M4A, FLAC, WMA, WAV and OGG file in those folders and the folders inside them. A big collection takes a while the first time; Cancel stops it. Later scans only read new and changed files.
3. Pick songs on the left and add them to your mix on the right.
4. Plug in a USB stick, choose it in Copy to, and click Copy.

=== Making a mix
## Your music (the left side)
Every song found, by artist. It shows the title and artist from the song's tags; songs with no tags use the file name ("Artist - Title.mp3").
- Type in the search box to find songs by title, artist, album or file name (every word must match); Clear (or Esc) empties it. Click a column heading to sort.
- Pick one song, or several with Ctrl or Shift, then click Add to mix (or press Enter, or double-click a song). You can also drag songs across to the mix.
- A tick in the In mix column shows the songs already in your mix.
## Your mix (the right side)
Your songs in the order they'll be copied, each with its number and length. Point at a song to see the name it will be copied as.
- Up and Down (or Ctrl+Up and Ctrl+Down) move the chosen songs; you can also drag a song to a new place.
- Remove (or Delete) takes songs out of the mix; Clear mix empties it.
- Shuffle puts the mix in a random order.
- Undo (Ctrl+Z) puts back the mix as it was before the last Shuffle, Remove, Clear mix, Open or Import.
- Drag music files or folders from File Explorer onto the mix to add them, even if they aren't in your music folders. Drag a playlist file on to bring its songs in.
- Give the mix a name in the box at the top: it names the mix's folder and its playlist.
Your mix is kept when you close the app, so it's there next time.
## How big is it?
The bar under the mix follows Copy to.
- With a USB stick chosen it shows how much of the stick's free space the mix needs, such as "1.2 GB of 14.2 GB free on MUSIC STICK (F:)"; if it won't fit it turns red and says how much too big it is.
- With a folder chosen it shows the free space on that folder's drive.
- With nothing chosen yet it shows the mix against an 80-minute audio CD.
The line under the bar always says whether the mix would fit on an 80-minute audio CD (by time) and on a 700 MB MP3 CD (by size), for when you burn a disc with another program.
## Play
Play (in either list) plays the chosen song here in the app so you can check it; click it again to stop. Nothing plays unless you click it. A song this app can't play opens in your usual music player instead.

=== Copying
## Copy to
Copy to lists the USB sticks and USB drives plugged in, with their free space; the list updates by itself when you plug one in or take one out. Choose A folder... to copy to any folder instead (Windows' own folder picker); the folder is remembered.
- Put the mix in its own folder: the songs go in a folder named after the mix (such as F:\Road Trip). Leave it off to put them straight on the stick or in the folder.
- Add a playlist (.m3u8): writes "<mix name>.m3u8" beside the songs, listing them in order, for players that use playlists.
## Copying
Click Copy to start. The songs are copied one at a time, in order, with a progress bar; Cancel stops after the song being copied, and never leaves half a song behind.
## It asks first
It asks before it changes anything that's already there:
- If files with the same names are already there, you choose Replace them, Skip them (keep the ones there) or Cancel.
- If the folder already has other music files (an older mix, say), it says so, as they'd play too; they're never deleted.
- If there isn't enough free space, nothing is copied.
- Songs whose files can't be found any more are left out, if you say so.
When it's done, Open folder shows the copied songs, and Eject safely removes the stick so you can take it out.
## Copy names
Settings has three ways of naming the copies:
- 01 - Artist - Title.mp3 (the usual way)
- 01 - Title.mp3
- 01 - the song's own file name (an old track number at its start is left off)
The numbers have two digits for up to 99 songs and three digits from 100 songs, so they always sort in the right order. Characters a file name can't have (such as : ? " / \ * < > |) are replaced or left out.
## Tips
- Most car stereos want a stick formatted as FAT32 and some only read MP3 (or MP3 and WMA).
- A few play files in the order they were copied rather than by name: this app copies them in order, so they play right either way.
- Phones and players that show up as a device rather than a drive letter aren't in the Copy to list: copy to a folder on your PC, then copy that folder across.

=== More
## Save, open and import
The Mix file button has Save mix (Ctrl+S), Open mix (Ctrl+O) and Import playlist (add to the end).
- Save mix... saves the mix as a mix file (.json) or as a playlist (.m3u8) that other programs can open.
- Open mix... opens a saved mix or playlist in place of the one you have.
- Import playlist... adds the songs from a playlist (.m3u, .m3u8, .pls or .wpl, such as one from Windows Media Player or Winamp) to the end of your mix.
Songs whose files can't be found are shown with "File not found"; they're left out when copying.
## Keyboard
- F1: this Help.
- Ctrl+F: the search box. Esc in a box: clear it.
- Enter on the left: add to the mix. Delete in the mix: remove.
- Ctrl+Up / Ctrl+Down: move. Ctrl+Z: undo.
- Ctrl+S: save the mix. Ctrl+O: open a mix.
## Settings
- The look (Light, Dark or the same as Windows, used from the next start).
- The copy names.
- Forget what was read (the next scan reads every file again).
- Settings stays open after Save; Close shuts it.
## Where things are kept
Your settings (music folders, copy names, where you copied to, window size and place) and the mix you're working on are kept in %APPDATA%\Mix CD & USB Builder (settings.json and current-mix.json). What was read from your music is kept in %LOCALAPPDATA%\Mix CD & USB Builder (music-cache.txt): it's only a cache, made again if you delete it. About shows the full paths.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region DATA
# ---------------------------------------------------------------------------
#  The library (what was found) and the mix
# ---------------------------------------------------------------------------
$script:Library = New-Object MixCd.Library
$script:Mix     = New-Object 'System.Collections.ObjectModel.ObservableCollection[MixCd.MixItem]'
$script:Undo    = $null   # the mix before the last Shuffle, Remove, Clear, Open or Import

function Get-Folders { return @($script:Settings.Folders | Where-Object { $_ }) }

function Get-Track([string]$Path) {
    <# The library's song for a path, else read its tags now; a file that isn't there gives a "missing" song. #>
    if (-not $script:ByPath) { $script:ByPath = $script:Library.ByPath() }
    $t = $null
    if ($script:ByPath.TryGetValue($Path, [ref]$t)) { return $t }
    if (Test-Path -LiteralPath $Path -PathType Leaf) { return [MixCd.Tags]::Read((New-Object IO.FileInfo $Path)) }
    return [MixCd.Tags]::Missing($Path)
}

function Save-Undo { $script:Undo = @{ Items = @($script:Mix); Name = $script:UI.TxtMixName.Text }; $script:UI.BtnUndo.IsEnabled = $true }

function Restore-Undo {
    if (-not $script:Undo) { return }
    $u = $script:Undo; $script:Undo = $null
    $script:Mix.Clear()
    foreach ($it in $u.Items) { $script:Mix.Add($it) }
    $script:UI.TxtMixName.Text = $u.Name
    Update-Mix
    Set-Status 'Put the mix back as it was.'
}

function Add-ToMix {
    <# Adds songs to the mix at Index (the end when -1), in the order given. #>
    param([object[]]$Tracks, [int]$Index = -1)
    $list = @($Tracks | Where-Object { $_ })
    if (-not $list.Count) { return 0 }
    if ($Index -lt 0 -or $Index -gt $script:Mix.Count) { $Index = $script:Mix.Count }
    $added = @()
    foreach ($t in $list) {
        $it = New-Object MixCd.MixItem $t
        $script:Mix.Insert($Index, $it); $Index++
        $added += $it
    }
    Update-Mix
    $script:UI.LstMix.SelectedItems.Clear()
    foreach ($it in $added) { [void]$script:UI.LstMix.SelectedItems.Add($it) }
    $script:UI.LstMix.ScrollIntoView($added[-1])
    return $list.Count
}

function Get-MusicFiles([string[]]$Paths) {
    <# Music files from dropped files and folders (folders read with everything inside them), in name order. #>
    $out = New-Object Collections.Generic.List[string]
    foreach ($p in $Paths) {
        if (Test-Path -LiteralPath $p -PathType Container) {
            $files = New-Object 'Collections.Generic.List[IO.FileInfo]'
            [MixCd.ScanJob]::Walk($p, $files, [Func[bool]] { $false })
            foreach ($f in ($files | Sort-Object FullName)) { $out.Add($f.FullName) }
        } elseif ([MixCd.Tags]::IsMusic($p)) { $out.Add($p) }
    }
    return , $out
}

function Update-Mix {
    <# Numbers the mix, works out the copy names, ticks the songs on the left and refreshes the totals and bar. #>
    $ui = $script:UI
    [MixCd.Names]::Assign($script:Mix, $script:Settings.Pattern)
    foreach ($it in $script:Mix) { $it.Missing = -not [IO.File]::Exists($it.Track.Path) }
    $script:Library.MarkInMix($script:Mix)
    $n = $script:Mix.Count
    $ui.TxtMixCount.Text = if ($n) { Get-Plural $n 'song' 'songs' } else { '' }
    $ui.PanelMixEmpty.Visibility = $(if ($n) { 'Collapsed' } else { 'Visible' })
    Update-Fill
    Update-Buttons
    $script:SaveTimer.Stop(); $script:SaveTimer.Start()
}

function Save-CurrentMix {
    try { [IO.File]::WriteAllText($script:CurrentPath, [MixCd.Playlists]::MixJson($script:Mix, $script:UI.TxtMixName.Text), (New-Object Text.UTF8Encoding($false))) }
    catch { Write-AppLog "current-mix.json couldn't be saved: $($_.Exception.Message)" }
}

function Get-MixFolderName {
    $n = [MixCd.Names]::Clean($script:UI.TxtMixName.Text)
    if (-not $n) { $n = 'My mix' }
    return $n
}
#endregion DATA

#region TARGET
# ---------------------------------------------------------------------------
#  Copy to: the USB sticks and drives plugged in, a folder, and how full the mix makes them
# ---------------------------------------------------------------------------
function Get-CopyDrives {
    <# USB sticks (removable drives) and USB hard drives, never the drive Windows is on. Each: Root, Label, Free, Total, Removable. #>
    $sys = [IO.Path]::GetPathRoot($env:SystemRoot)
    $usb = @{}
    try {
        Get-Disk -ErrorAction Stop | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsBoot -and -not $_.IsSystem } |
            Get-Partition -ErrorAction SilentlyContinue | Where-Object { [int][char]$_.DriveLetter -gt 0 } |
            ForEach-Object { $usb["$($_.DriveLetter):\"] = $true }
    } catch { Write-Verbose "No disk list: $($_.Exception.Message)" }
    $list = @()
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        try {
            if (-not $d.IsReady -or $d.Name -ieq $sys) { continue }
            $removable = $d.DriveType -eq 'Removable'
            if (-not $removable -and -not ($d.DriveType -eq 'Fixed' -and $usb[$d.Name])) { continue }
            $label = if ($d.VolumeLabel) { $d.VolumeLabel } elseif ($removable) { 'USB stick' } else { 'USB drive' }
            $list += [pscustomobject]@{ Root = $d.Name; Label = $label; Free = $d.AvailableFreeSpace; Total = $d.TotalSize; Removable = $removable; Format = $d.DriveFormat }
        } catch { Write-Verbose "Drive $($d.Name): $($_.Exception.Message)" }
    }
    if ($env:MCB_FAKE_DRIVE -and (Test-Path -LiteralPath $env:MCB_FAKE_DRIVE)) {   # tests and screenshots only: a made-up stick that is really a folder, and no real drives
        $list = @()
        $free = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($env:MCB_FAKE_DRIVE))).AvailableFreeSpace
        $list += [pscustomobject]@{ Root = $env:MCB_FAKE_DRIVE; Label = 'MUSIC STICK'; Free = [Math]::Min($free, 15200MB); Total = 15.5GB; Removable = $true; Format = 'FAT32'; Fake = $true }
    }
    return $list
}

function Get-DriveSignature {
    $s = foreach ($d in [IO.DriveInfo]::GetDrives()) { try { "$($d.Name)$($d.IsReady)" } catch { $d.Name } }  # deliberate: a drive that cannot be asked is noted by its letter only
    return ($s -join '|')
}

function Get-DriveText($d) {
    $letter = if ($d.Fake) { 'F:' } else { $d.Root.TrimEnd('\') }
    return '{0} ({1})' -f $d.Label, $letter
}

function Update-Targets {
    <# Fills Copy to, keeping the choice where it can. #>
    $ui = $script:UI
    $script:Filling = $true
    try {
        $keep = $script:Settings.Target
        $ui.CmbTarget.Items.Clear()
        $script:Drives = @(Get-CopyDrives)
        foreach ($d in $script:Drives) {
            $item = New-Object Windows.Controls.ComboBoxItem
            $item.Content = '{0}  {1}  {2} free of {3}' -f (Get-DriveText $d), $script:Dot, [MixCd.Text]::Size($d.Free), [MixCd.Text]::Size($d.Total)
            $item.Tag = [pscustomobject]@{ Kind = 'drive'; Path = $d.Root; Drive = $d }
            [void]$ui.CmbTarget.Items.Add($item)
        }
        if (-not $script:Drives.Count) {
            $item = New-Object Windows.Controls.ComboBoxItem
            $item.Content = 'No USB stick found: plug one in'; $item.IsEnabled = $false
            [void]$ui.CmbTarget.Items.Add($item)
        }
        $folder = $script:Settings.LastFolder
        if ($folder) {
            $item = New-Object Windows.Controls.ComboBoxItem
            $item.Content = "Folder: $folder"
            $item.Tag = [pscustomobject]@{ Kind = 'folder'; Path = $folder; Drive = $null }
            [void]$ui.CmbTarget.Items.Add($item)
        }
        $pick = New-Object Windows.Controls.ComboBoxItem
        $pick.Content = 'A folder...'; $pick.Tag = [pscustomobject]@{ Kind = 'pick'; Path = ''; Drive = $null }
        [void]$ui.CmbTarget.Items.Add($pick)
        $ui.CmbTarget.SelectedItem = $null
        foreach ($i in $ui.CmbTarget.Items) { if ($i.Tag -and $i.Tag.Kind -ne 'pick' -and $keep -and $i.Tag.Path -ieq $keep) { $ui.CmbTarget.SelectedItem = $i; break } }
    } finally { $script:Filling = $false }
    Update-Fill
    Update-Buttons
}

function Get-Target {
    $i = $script:UI.CmbTarget.SelectedItem
    if (-not $i -or -not $i.Tag -or $i.Tag.Kind -eq 'pick') { return $null }
    return $i.Tag
}

function Select-TargetFolder {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Pick the folder to copy the mix to'
    if ($script:Settings.LastFolder) { $dlg.SelectedPath = $script:Settings.LastFolder }
    if ($dlg.ShowDialog($script:Window) -eq 'OK') {
        $p = $dlg.SelectedPath
        $script:Settings.LastFolder = $p; $script:Settings.Target = $p; Save-AppSetting
        Set-Status "The mix will be copied to $p."
    }
    Update-Targets
}

function Get-FreeSpace([string]$Path) {
    try {
        $t = Get-Target
        if ($t -and $t.Drive -and $t.Drive.Fake) { return [long]$t.Drive.Free }
        return [long](New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Path))).AvailableFreeSpace
    } catch { return -1 }  # deliberate: -1 makes the caller say it cannot read the free space
}

function Update-Fill {
    <# The bar follows Copy to: the mix's size against the stick's (or the folder's drive's) free space;
       with nothing chosen, its time against an 80-minute audio CD. The line under it: audio CD and MP3 CD. #>
    $ui = $script:UI
    $secs = 0.0; [long]$bytes = 0
    foreach ($it in $script:Mix) { if (-not $it.Missing) { $secs += $it.Track.Seconds; $bytes += $it.Track.Size } }
    $n = $script:Mix.Count
    $ui.TxtTotals.Text = if ($n) { '{0}  {1}  {2}' -f [MixCd.Text]::Clock0($secs), $script:Dot, [MixCd.Text]::Size($bytes) } else { 'Empty' }
    $cd = 80 * 60; $mp3 = 700MB
    $cdText = if ($secs -le $cd) { 'Audio CD (80 min): fits, {0} to spare' -f [MixCd.Text]::Clock0($cd - $secs) } else { 'Audio CD (80 min): too long by {0}' -f [MixCd.Text]::Clock0($secs - $cd) }
    $mp3Text = if ($bytes -le $mp3) { 'MP3 CD (700 MB): fits' } else { 'MP3 CD (700 MB): too big by {0}' -f [MixCd.Text]::Size($bytes - $mp3) }
    $ui.TxtCdLine.Text = "$cdText   $script:Dot   $mp3Text"
    $t = Get-Target
    $ok = $true
    if ($t) {
        $free = Get-FreeSpace $t.Path
        $where = if ($t.Kind -eq 'drive') { Get-DriveText $t.Drive } else { 'drive ' + ([IO.Path]::GetPathRoot($t.Path)).TrimEnd('\') }
        if ($free -lt 0) { $ui.BarFill.Value = 0; $ui.TxtFill.Text = "Can't read the free space on $where. Is it still plugged in?"; $ok = $false }
        else {
            $ok = $bytes -le $free
            $ui.BarFill.Value = if ($free -gt 0) { [Math]::Min(100, 100.0 * $bytes / $free) } else { 100 }
            $ui.TxtFill.Text = if ($ok) { '{0} of {1} free on {2}' -f [MixCd.Text]::Size($bytes), [MixCd.Text]::Size($free), $where }
                               else { "Won't fit: {0} too big for the {1} free on {2}" -f [MixCd.Text]::Size($bytes - $free), [MixCd.Text]::Size($free), $where }
        }
    } else {
        $ok = $secs -le $cd
        $ui.BarFill.Value = [Math]::Min(100, 100.0 * $secs / $cd)
        $ui.TxtFill.Text = if ($ok) { '{0} of an 80-minute audio CD  {1}  choose where to copy to below' -f [MixCd.Text]::Clock0($secs), $script:Dot }
                           else { 'Too long for an 80-minute audio CD by {0}' -f [MixCd.Text]::Clock0($secs - $cd) }
    }
    $ui.BarFill.Foreground = Get-Brush $(if ($ok) { 'Fill' } else { 'BadFill' })
    $ui.TxtFill.Foreground = Get-Brush $(if ($ok) { 'Ink' } else { 'Bad' })
}
#endregion TARGET

#region FORMS
# ---------------------------------------------------------------------------
#  Music folders and Settings
# ---------------------------------------------------------------------------
function Show-FoldersForm {
    <# The music folders: Add folder (Windows' own folder picker), Remove folder. Returns $true when they changed. #>
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="760" Height="540" MinWidth="560" MinHeight="380" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,18,22,16">
    <TextBlock DockPanel.Dock="Top" Text="Music folders" FontSize="18" FontWeight="SemiBold"/>
    <TextBlock DockPanel.Dock="Top" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,4,0,12"
               Text="The folders your music is in. Scan my music reads these and every folder inside them. Removing one here takes it off the list only: nothing on your PC is touched."/>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <Button x:Name="BtnDone" DockPanel.Dock="Right" Content="Close" Margin="0" MinWidth="84" IsCancel="True"/>
      <StackPanel Orientation="Horizontal">
        <Button x:Name="BtnAdd" Style="{StaticResource Accent}">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" Style="{StaticResource IconText}"/><TextBlock Text="Add folder..."/></StackPanel>
        </Button>
        <Button x:Name="BtnRemove" IsEnabled="False">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE738;" Style="{StaticResource IconText}"/><TextBlock Text="Remove folder"/></StackPanel>
        </Button>
        <Button x:Name="BtnOpen" Content="Open" IsEnabled="False" ToolTip="Open the folder in File Explorer"/>
      </StackPanel>
    </DockPanel>
    <Border Style="{StaticResource Card}" Background="{Field}" Padding="6">
      <Grid>
        <ListBox x:Name="LstFolders" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
        <TextBlock x:Name="TxtNone" Text="No music folders yet. Click Add folder... to pick one." Foreground="{Soft}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Grid>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $script:Window
    $w.Title = "Music folders - $script:AppName"
    $lst = $w.FindName('LstFolders'); $none = $w.FindName('TxtNone')
    $btnRemove = $w.FindName('BtnRemove'); $btnOpen = $w.FindName('BtnOpen')
    $script:FoldersChanged = $false
    $fill = {
        $lst.Items.Clear()
        foreach ($f in Get-Folders) {
            $tb = New-Object Windows.Controls.TextBlock
            $tb.Text = $f; $tb.TextTrimming = 'CharacterEllipsis'; $tb.ToolTip = $f; $tb.Tag = $f; $tb.Foreground = Get-Brush 'Ink'
            if (-not (Test-Path -LiteralPath $f)) { $tb.Text = "$f   (not found: is the drive connected?)"; $tb.Foreground = Get-Brush 'Warn' }
            [void]$lst.Items.Add($tb)
        }
        $none.Visibility = $(if ($lst.Items.Count) { 'Collapsed' } else { 'Visible' })
        $btnRemove.IsEnabled = $false; $btnOpen.IsEnabled = $false
    }
    & $fill
    $lst.Add_SelectionChanged({ $on = $null -ne $lst.SelectedItem; $btnRemove.IsEnabled = $on; $btnOpen.IsEnabled = $on })
    $w.FindName('BtnAdd').Add_Click({
            $dlg = New-Object HomeTools.FolderDialog
            $dlg.Description = 'Pick a folder your music is in'
            $first = @(Get-Folders)[0]
            if ($first) { $dlg.SelectedPath = $first }
            if ($dlg.ShowDialog($w) -ne 'OK') { return }
            $p = $dlg.SelectedPath.TrimEnd('\')
            if ($p.Length -eq 2) { $p += '\' }   # a whole drive, such as M:\
            $have = Get-Folders
            if ($have | Where-Object { $_ -ieq $p }) { return }
            # A folder inside one already on the list (or holding one) would be read twice.
            $inside = $have | Where-Object { $p.StartsWith($_.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
            if ($inside) { [void](Show-AppMessage "$p is inside $inside, which is already on the list, so it's read already." -Owner $w); return }
            $holds = @($have | Where-Object { $_.StartsWith($p.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) })
            if ($holds.Count) {
                if (-not (Show-AppMessage "$p holds $($holds -join ', '), already on the list. Put $p on the list in its place?" -YesText 'Yes, use it' -NoText 'Cancel' -Owner $w)) { return }
                $have = @($have | Where-Object { $holds -notcontains $_ })
            }
            $script:Settings.Folders = @($have) + $p
            Save-AppSetting
            $script:FoldersChanged = $true
            & $fill
        })
    $btnRemove.Add_Click({
            $f = [string]$lst.SelectedItem.Tag
            if (-not $f) { return }
            $script:Settings.Folders = @(Get-Folders | Where-Object { $_ -ne $f })
            Save-AppSetting
            $script:FoldersChanged = $true
            & $fill
        })
    $btnOpen.Add_Click({ $f = [string]$lst.SelectedItem.Tag; if ($f -and (Test-Path -LiteralPath $f)) { Start-Process explorer.exe -ArgumentList "`"$f`"" } })
    $w.FindName('BtnDone').Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:FoldersChanged
}

function Show-Settings {
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="760" Height="640" MinWidth="620" MinHeight="520" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,14,22,16">
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
        <Button x:Name="BtnClose" Content="Close" MinWidth="84" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="TxtSaved" Foreground="{Good}" VerticalAlignment="Center" TextWrapping="Wrap"/>
    </DockPanel>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="0,0,8,0">
        <TextBlock Text="Look" Style="{StaticResource Section}" Margin="0,4,0,2"/>
        <StackPanel Orientation="Horizontal">
          <RadioButton x:Name="RbSystem" Content="Same as Windows" GroupName="Look" Margin="0,8,24,0"/>
          <RadioButton x:Name="RbLight" Content="Light" GroupName="Look" Margin="0,8,24,0"/>
          <RadioButton x:Name="RbDark" Content="Dark" GroupName="Look"/>
        </StackPanel>
        <TextBlock Text="Used from the next start." Foreground="{Soft}" FontSize="12.5" Margin="0,6,0,0"/>

        <TextBlock Text="Copy names" Style="{StaticResource Section}"/>
        <TextBlock TextWrapping="Wrap" Foreground="{Soft}" FontSize="12.5" Text="What the songs are called when they're copied. The number keeps them in your order: two digits up to 99 songs, three from 100."/>
        <RadioButton x:Name="RbArtistTitle" GroupName="Pattern" Content="01 - Artist - Title.mp3"/>
        <RadioButton x:Name="RbTitle" GroupName="Pattern" Content="01 - Title.mp3"/>
        <RadioButton x:Name="RbOriginal" GroupName="Pattern" Content="01 - the song's own file name (an old track number at its start is left off)"/>
        <TextBlock x:Name="TxtExample" Foreground="{Soft}" FontSize="12.5" Margin="28,10,0,0" TextWrapping="Wrap"/>

        <TextBlock Text="Kept on this PC" Style="{StaticResource Section}"/>
        <DockPanel Margin="0,2,0,0">
          <Button x:Name="BtnForgetCache" DockPanel.Dock="Right" Content="Forget what was read" Style="{StaticResource Small}" Margin="0"/>
          <TextBlock x:Name="TxtCacheInfo" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </DockPanel>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $script:Window
    $w.Title = "Settings - $script:AppName"
    $f = @{}
    foreach ($n in 'RbSystem', 'RbLight', 'RbDark', 'RbArtistTitle', 'RbTitle', 'RbOriginal', 'TxtExample', 'BtnForgetCache', 'TxtCacheInfo', 'BtnSave', 'BtnClose', 'TxtSaved') { $f[$n] = $w.FindName($n) }
    switch ($script:Settings.Look) { 'Light' { $f.RbLight.IsChecked = $true } 'Dark' { $f.RbDark.IsChecked = $true } default { $f.RbSystem.IsChecked = $true } }
    switch ($script:Settings.Pattern) { 'title' { $f.RbTitle.IsChecked = $true } 'original' { $f.RbOriginal.IsChecked = $true } default { $f.RbArtistTitle.IsChecked = $true } }
    $pickPattern = { if ($f.RbTitle.IsChecked) { 'title' } elseif ($f.RbOriginal.IsChecked) { 'original' } else { 'artist-title' } }
    $showExample = {
        $first = @($script:Mix)[0]
        if ($first) { $f.TxtExample.Text = 'The first song in your mix would be: ' + [MixCd.Names]::CopyName((& $pickPattern), 1, [MixCd.Names]::Digits($script:Mix.Count), $first.Track) }
        else { $f.TxtExample.Text = 'Add songs to your mix to see an example here.' }
    }
    foreach ($rb in $f.RbArtistTitle, $f.RbTitle, $f.RbOriginal) { $rb.Add_Checked({ & $showExample }) }
    & $showExample
    $fillCache = {
        $cacheSize = if (Test-Path -LiteralPath $script:CachePath) { [MixCd.Text]::Size((Get-Item -LiteralPath $script:CachePath).Length) } else { 'nothing yet' }
        $f.TxtCacheInfo.Text = "What was read from your music ($cacheSize). Forgetting it makes the next scan read every file again."
    }
    & $fillCache
    $f.BtnForgetCache.Add_Click({
            if ($script:ScanJob -and -not $script:ScanJob.Finished) { [void](Show-AppMessage 'A scan is running. Wait for it to finish (or Cancel it) first.' -Owner $w); return }
            if (-not (Show-AppMessage 'Forget what was read from your music? The songs shown now stay until the next scan, which reads every file again.' -YesText 'Forget it' -NoText 'Cancel' -Owner $w)) { return }
            Remove-Item -LiteralPath $script:CachePath -Force -ErrorAction SilentlyContinue
            & $fillCache
        })
    $f.BtnSave.Add_Click({
            $look = if ($f.RbLight.IsChecked) { 'Light' } elseif ($f.RbDark.IsChecked) { 'Dark' } else { 'System' }
            $lookChanged = $look -ne $script:Settings.Look
            $script:Settings.Look = $look
            $script:Settings.Pattern = & $pickPattern
            Save-AppSetting
            Update-Mix
            $f.TxtSaved.Text = if ($lookChanged) { 'Saved. The look changes from the next start.' } else { 'Saved.' }
        })
    $f.BtnClose.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
}
#endregion FORMS

#region SCREEN
# ---------------------------------------------------------------------------
#  Main window: your music on the left, your mix on the right, Copy to at the bottom
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1600" Height="1000" MinWidth="1200" MinHeight="760" WindowStartupLocation="CenterScreen" AllowDrop="True"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="GripThumb" TargetType="Thumb">
      <Setter Property="Width" Value="8"/><Setter Property="Cursor" Value="SizeWE"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FontSize" Value="13"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="DataGridColumnHeader">
        <Grid>
          <Border x:Name="B" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="10,9,10,9">
            <StackPanel Orientation="Horizontal">
              <ContentPresenter VerticalAlignment="Center"/>
              <TextBlock x:Name="Arrow" FontFamily="Segoe MDL2 Assets" FontSize="9" Margin="7,1,0,0" Foreground="{Accent}" VerticalAlignment="Center"/>
            </StackPanel>
          </Border>
          <Thumb x:Name="PART_LeftHeaderGripper" HorizontalAlignment="Left" Style="{StaticResource GripThumb}"/>
          <Thumb x:Name="PART_RightHeaderGripper" HorizontalAlignment="Right" Style="{StaticResource GripThumb}"/>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="SortDirection" Value="Ascending"><Setter TargetName="Arrow" Property="Text" Value="&#xE70E;"/></Trigger>
          <Trigger Property="SortDirection" Value="Descending"><Setter TargetName="Arrow" Property="Text" Value="&#xE70D;"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="DataGridRow">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="ItemsControl.AlternationIndex" Value="1"><Setter Property="Background" Value="{Band}"/></Trigger>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Hover}"/></Trigger>
        <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="{Select}"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="DataGridCell">
        <Border Background="Transparent" Padding="10,0"><ContentPresenter VerticalAlignment="Center"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="MixRow" TargetType="ListBoxItem" BasedOn="{StaticResource {x:Type ListBoxItem}}">
      <Setter Property="ToolTip" Value="{Binding Tip}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="10,7"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <DockPanel>
    <!-- Top: name, Music folders, Scan my music, Settings, Help and About -->
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnFolders" ToolTip="Add or remove the folders your music is in">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8B7;" Style="{StaticResource IconText}"/><TextBlock Text="Music folders..."/></StackPanel>
          </Button>
          <Button x:Name="BtnScan" Style="{StaticResource Accent}" Margin="0,0,18,0" ToolTip="Read your music folders (only new and changed files after the first time)">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72C;" Style="{StaticResource IconText}"/><TextBlock Text="Scan my music"/></StackPanel>
          </Button>
          <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}" ToolTip="F1"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="38" Height="38" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Mix CD &amp; USB Builder" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock Text="Your songs in your order, numbered and copied to a USB stick or folder" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>

    <!-- Bottom: status, scan progress -->
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,8">
      <DockPanel VerticalAlignment="Center">
        <TextBlock x:Name="TxtCounts" DockPanel.Dock="Right" VerticalAlignment="Center" Foreground="{Soft}" Margin="18,0,0,0"/>
        <StackPanel x:Name="PanelBusy" DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed" Margin="0,0,14,0">
          <ProgressBar x:Name="BarBusy" Width="180" VerticalAlignment="Center" Margin="0,0,10,0"/>
          <Button x:Name="BtnCancelScan" Content="Cancel" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Foreground="{Soft}"/>
      </DockPanel>
    </Border>

    <!-- Copy to -->
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,12">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="460"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <TextBlock Text="Copy to:" FontWeight="SemiBold" VerticalAlignment="Center" Margin="0,0,10,0"/>
        <ComboBox Grid.Column="1" x:Name="CmbTarget" ToolTip="The USB sticks and drives plugged in, or a folder. The list updates when you plug one in."/>
        <WrapPanel Grid.Column="2" VerticalAlignment="Center" Margin="18,0,12,0">
          <CheckBox x:Name="ChkOwnFolder" Margin="0,4,22,4" ToolTip="The songs go in a folder named after the mix, such as F:\Road Trip">
            <TextBlock x:Name="TxtOwnFolder" Text="Put the mix in its own folder"/>
          </CheckBox>
          <CheckBox x:Name="ChkPlaylist" Content="Add a playlist (.m3u8)" Margin="0,4,22,4" ToolTip="Writes a playlist of the mix, in order, beside the songs"/>
        </WrapPanel>
        <StackPanel Grid.Column="3" Orientation="Horizontal" VerticalAlignment="Center">
          <StackPanel x:Name="PanelCopying" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed" Margin="0,0,10,0">
            <StackPanel VerticalAlignment="Center" Width="300" Margin="0,0,10,0">
              <ProgressBar x:Name="BarCopy" Height="6"/>
              <TextBlock x:Name="TxtCopy" Foreground="{Soft}" FontSize="12.5" Margin="0,5,0,0" TextTrimming="CharacterEllipsis"/>
            </StackPanel>
            <Button x:Name="BtnCancelCopy" Content="Cancel" Style="{StaticResource Small}" Margin="0"/>
          </StackPanel>
          <Button x:Name="BtnOpenDest" Visibility="Collapsed" ToolTip="Open the copied songs in File Explorer">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE838;" Style="{StaticResource IconText}"/><TextBlock Text="Open folder"/></StackPanel>
          </Button>
          <Button x:Name="BtnEject" Visibility="Collapsed" ToolTip="Safely remove the stick, so you can take it out">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7E8;" Style="{StaticResource IconText}"/><TextBlock Text="Eject"/></StackPanel>
          </Button>
          <Button x:Name="BtnCopy" Style="{StaticResource Accent}" Margin="0" Padding="20,9" IsEnabled="False">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8C8;" Style="{StaticResource IconText}"/><TextBlock x:Name="TxtCopyButton" Text="Copy"/></StackPanel>
          </Button>
        </StackPanel>
      </Grid>
    </Border>

    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="11*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="9*"/></Grid.ColumnDefinitions>

      <!-- Your music -->
      <Border Style="{StaticResource Card}" ClipToBounds="True">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="16,12,16,10">
            <TextBlock DockPanel.Dock="Left" Text="Your music" Style="{StaticResource Heading}" Margin="0,0,10,0"/>
            <TextBlock x:Name="TxtLibCount" DockPanel.Dock="Left" Foreground="{Soft}" VerticalAlignment="Center" FontSize="13"/>
            <DockPanel Width="420" HorizontalAlignment="Right">
              <Button x:Name="BtnClearSearch" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" IsEnabled="False" ToolTip="Empty the search box (Esc)"/>
              <Grid>
                <TextBox x:Name="TxtSearch" Height="34"/>
                <TextBlock x:Name="TxtSearchHint" Text="Search titles, artists, albums or files" Foreground="{Soft}" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
              </Grid>
            </DockPanel>
          </DockPanel>
          <Border DockPanel.Dock="Bottom" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="12,10">
            <DockPanel>
              <TextBlock x:Name="TxtLibPicked" DockPanel.Dock="Right" Foreground="{Soft}" VerticalAlignment="Center" Margin="12,0,0,0"/>
              <StackPanel Orientation="Horizontal">
                <Button x:Name="BtnAdd" Style="{StaticResource Accent}" IsEnabled="False" ToolTip="Add the chosen songs to the end of your mix (Enter, or double-click)">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="Add to mix"/><TextBlock Text="&#xE72A;" Style="{StaticResource IconText}" Margin="8,1,0,0"/></StackPanel>
                </Button>
                <Button x:Name="BtnPlayLib" IsEnabled="False" ToolTip="Play the chosen song here; click again to stop">
                  <StackPanel Orientation="Horizontal"><TextBlock x:Name="IcoPlayLib" Text="&#xE768;" Style="{StaticResource IconText}"/><TextBlock x:Name="TxtPlayLib" Text="Play"/></StackPanel>
                </Button>
              </StackPanel>
            </DockPanel>
          </Border>
          <Grid>
            <DataGrid x:Name="GridLib" AutoGenerateColumns="False" IsReadOnly="True" HeadersVisibility="Column" GridLinesVisibility="None"
                      Background="Transparent" AlternationCount="2" BorderThickness="0" Foreground="{Ink}"
                      SelectionMode="Extended" SelectionUnit="FullRow" CanUserResizeRows="False" CanUserAddRows="False" CanUserDeleteRows="False"
                      CanUserReorderColumns="True" RowHeight="34" EnableRowVirtualization="True" EnableColumnVirtualization="True"
                      VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling" HorizontalScrollBarVisibility="Auto"
                      FocusVisualStyle="{x:Null}">
              <DataGrid.Resources>
                <SolidColorBrush x:Key="{x:Static SystemColors.ControlBrushKey}" Color="Transparent"/>
                <Style TargetType="TextBlock"><Setter Property="TextTrimming" Value="CharacterEllipsis"/></Style>
              </DataGrid.Resources>
              <DataGrid.Columns>
                <DataGridTextColumn Header="Title" Binding="{Binding Display}" Width="2*" MinWidth="150" SortMemberPath="Display"/>
                <DataGridTextColumn Header="Artist" Binding="{Binding Artist}" Width="1.4*" MinWidth="110"/>
                <DataGridTextColumn Header="Album" Binding="{Binding Album}" Width="1.3*" MinWidth="90"/>
                <DataGridTextColumn Header="Length" Binding="{Binding Length}" Width="70" SortMemberPath="Seconds"/>
                <DataGridTextColumn Header="Type" Binding="{Binding Type}" Width="60"/>
                <DataGridTemplateColumn Header="In mix" Width="66" SortMemberPath="InMix">
                  <DataGridTemplateColumn.CellTemplate><DataTemplate>
                    <TextBlock Text="{Binding InMixMark}" Foreground="{Accent}" FontWeight="Bold" HorizontalAlignment="Center"/>
                  </DataTemplate></DataGridTemplateColumn.CellTemplate>
                </DataGridTemplateColumn>
              </DataGrid.Columns>
            </DataGrid>
            <StackPanel x:Name="PanelWelcome" VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="520" Visibility="Collapsed">
              <Image x:Name="ImgBig" Width="96" Height="96" Margin="0,0,0,16" RenderOptions.BitmapScalingMode="HighQuality"/>
              <TextBlock x:Name="TxtWelcome" TextWrapping="Wrap" TextAlignment="Center" FontSize="15" LineHeight="23"/>
              <Button x:Name="BtnWelcome" Style="{StaticResource Accent}" HorizontalAlignment="Center" Margin="0,18,0,0"/>
            </StackPanel>
            <TextBlock x:Name="TxtLibEmpty" VerticalAlignment="Center" HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap" MaxWidth="480" Foreground="{Soft}" Visibility="Collapsed"/>
          </Grid>
        </DockPanel>
      </Border>

      <!-- Your mix -->
      <Border Grid.Column="2" Style="{StaticResource Card}" ClipToBounds="True">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="16,12,16,10">
            <TextBlock DockPanel.Dock="Left" Text="Your mix (in order)" Style="{StaticResource Heading}" Margin="0,0,10,0"/>
            <TextBlock x:Name="TxtMixCount" DockPanel.Dock="Left" Foreground="{Soft}" VerticalAlignment="Center" FontSize="13"/>
            <DockPanel Width="300" HorizontalAlignment="Right">
              <Button x:Name="BtnClearName" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" IsEnabled="False" ToolTip="Empty the mix name"/>
              <Grid>
                <TextBox x:Name="TxtMixName" Height="34" MaxLength="80"/>
                <TextBlock x:Name="TxtNameHint" Text="Name your mix" Foreground="{Soft}" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
              </Grid>
            </DockPanel>
          </DockPanel>
          <!-- Size and time -->
          <Border DockPanel.Dock="Bottom" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="16,12,16,12">
            <StackPanel>
              <DockPanel>
                <TextBlock x:Name="TxtTotals" DockPanel.Dock="Right" FontWeight="SemiBold" Margin="12,0,0,0"/>
                <TextBlock x:Name="TxtFill" TextTrimming="CharacterEllipsis"/>
              </DockPanel>
              <ProgressBar x:Name="BarFill" Style="{StaticResource FillBar}" Margin="0,8,0,6"/>
              <TextBlock x:Name="TxtCdLine" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis"/>
            </StackPanel>
          </Border>
          <Border DockPanel.Dock="Bottom" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="12,10">
            <WrapPanel>
              <Button x:Name="BtnUp" Style="{StaticResource Small}" IsEnabled="False" ToolTip="Move the chosen songs up (Ctrl+Up)">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74A;" Style="{StaticResource IconText}" Margin="0,1,6,0"/><TextBlock Text="Up"/></StackPanel>
              </Button>
              <Button x:Name="BtnDown" Style="{StaticResource Small}" IsEnabled="False" ToolTip="Move the chosen songs down (Ctrl+Down)">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74B;" Style="{StaticResource IconText}" Margin="0,1,6,0"/><TextBlock Text="Down"/></StackPanel>
              </Button>
              <Button x:Name="BtnRemove" Style="{StaticResource Small}" IsEnabled="False" ToolTip="Take the chosen songs out of the mix (Delete)">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE738;" Style="{StaticResource IconText}" Margin="0,1,6,0"/><TextBlock Text="Remove"/></StackPanel>
              </Button>
              <Button x:Name="BtnPlayMix" Style="{StaticResource Small}" IsEnabled="False" ToolTip="Play the chosen song here; click again to stop">
                <StackPanel Orientation="Horizontal"><TextBlock x:Name="IcoPlayMix" Text="&#xE768;" Style="{StaticResource IconText}" Margin="0,1,6,0"/><TextBlock x:Name="TxtPlayMix" Text="Play"/></StackPanel>
              </Button>
              <Button x:Name="BtnShuffle" Style="{StaticResource Small}" IsEnabled="False" ToolTip="Put the mix in a random order (Undo puts it back)">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8B1;" Style="{StaticResource IconText}" Margin="0,1,6,0"/><TextBlock Text="Shuffle"/></StackPanel>
              </Button>
              <Button x:Name="BtnUndo" Style="{StaticResource Small}" IsEnabled="False" ToolTip="Put the mix back as it was before the last Shuffle, Remove, Clear mix, Open or Import (Ctrl+Z)">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7A7;" Style="{StaticResource IconText}" Margin="0,1,6,0"/><TextBlock Text="Undo"/></StackPanel>
              </Button>
              <Button x:Name="BtnClearMix" Style="{StaticResource Small}" IsEnabled="False" ToolTip="Take every song out of the mix">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74D;" Style="{StaticResource IconText}" Margin="0,1,6,0"/><TextBlock Text="Clear mix"/></StackPanel>
              </Button>
              <Button x:Name="BtnMixMenu" Style="{StaticResource Small}" Margin="0" ToolTip="Save mix, Open mix and Import playlist">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74E;" Style="{StaticResource IconText}" Margin="0,1,6,0"/><TextBlock Text="Mix file"/><TextBlock Text="&#xE70D;" Style="{StaticResource IconText}" FontSize="9" Margin="6,2,0,0"/></StackPanel>
                <Button.ContextMenu>
                  <ContextMenu x:Name="MnuMix">
                    <MenuItem x:Name="MnuSave" Header="Save mix...   (Ctrl+S)"/>
                    <MenuItem x:Name="MnuOpen" Header="Open mix...   (Ctrl+O)"/>
                    <Separator/>
                    <MenuItem x:Name="MnuImport" Header="Import playlist (add to the end)..."/>
                  </ContextMenu>
                </Button.ContextMenu>
              </Button>
            </WrapPanel>
          </Border>
          <Grid>
            <ListBox x:Name="LstMix" Background="Transparent" BorderThickness="0" SelectionMode="Extended" AllowDrop="True"
                     ItemContainerStyle="{StaticResource MixRow}" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                     VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling">
              <ListBox.ItemTemplate><DataTemplate>
                <DockPanel>
                  <Border DockPanel.Dock="Left" Background="{Fill}" CornerRadius="5" Padding="7,3" Margin="0,0,12,0" VerticalAlignment="Center" MinWidth="40">
                    <TextBlock Text="{Binding Number}" Foreground="#FFFFFF" FontWeight="SemiBold" FontSize="13" HorizontalAlignment="Center"/>
                  </Border>
                  <TextBlock DockPanel.Dock="Right" Text="{Binding Length}" Foreground="{Soft}" Margin="12,0,0,0" VerticalAlignment="Center"/>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="{Binding Title}" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Sub" Text="{Binding SubLine}" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis"/>
                  </StackPanel>
                </DockPanel>
                <DataTemplate.Triggers>
                  <DataTrigger Binding="{Binding Missing}" Value="True"><Setter TargetName="Sub" Property="Foreground" Value="{Warn}"/></DataTrigger>
                </DataTemplate.Triggers>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
            <StackPanel x:Name="PanelMixEmpty" VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="380" IsHitTestVisible="False">
              <TextBlock Text="&#xE93C;" FontFamily="Segoe MDL2 Assets" FontSize="40" Foreground="{Line}" HorizontalAlignment="Center" Margin="0,0,0,12"/>
              <TextBlock TextWrapping="Wrap" TextAlignment="Center" Foreground="{Soft}" LineHeight="21"
                         Text="Your mix is empty. Pick songs on the left and click Add to mix, or drag songs, folders or a playlist here."/>
            </StackPanel>
          </Grid>
        </DockPanel>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
    $script:UI.TxtStatus.ToolTip = $Text
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        Set-Status "Something went wrong: $($_.Exception.Message)" 'Bad'
    }
}

function Test-Copying { return [bool]($script:CopyJob -and -not $script:CopyJob.Finished) }

function Update-View {
    <# Fills the left-hand list for the search, keeping the sort. #>
    $ui = $script:UI
    $sorts = @($ui.GridLib.Items.SortDescriptions)
    $sortCols = @($ui.GridLib.Columns | Where-Object { $_.SortDirection } | ForEach-Object { @{ Col = $_; Dir = $_.SortDirection } })
    $rows = $script:Library.Filter($ui.TxtSearch.Text)
    $ui.GridLib.ItemsSource = $rows
    foreach ($s in $sorts) { $ui.GridLib.Items.SortDescriptions.Add($s) }
    foreach ($c in $sortCols) { $c.Col.SortDirection = $c.Dir }
    $total = $script:Library.Tracks.Count
    $ui.TxtLibCount.Text = if (-not $total) { '' } elseif ($rows.Count -eq $total) { Get-Plural $total 'song' 'songs' } else { '{0:N0} of {1}' -f $rows.Count, (Get-Plural $total 'song' 'songs') }
    $ui.TxtCounts.Text = if ($total) { '{0} in {1}' -f (Get-Plural $total 'song' 'songs'), (Get-Plural @(Get-Folders).Count 'music folder' 'music folders') } else { '' }

    $folders = Get-Folders
    $ui.PanelWelcome.Visibility = 'Collapsed'; $ui.TxtLibEmpty.Visibility = 'Collapsed'
    if (-not $folders.Count) {
        $ui.TxtWelcome.Text = "Pick the folders your music is in, then click Scan my music.`nYour music files are only read, never changed."
        $ui.BtnWelcome.Content = 'Add a music folder...'; $ui.BtnWelcome.Tag = 'folders'
        $ui.PanelWelcome.Visibility = 'Visible'
    } elseif (-not $total) {
        $ui.TxtWelcome.Text = "Ready to read $(Get-Plural $folders.Count 'music folder' 'music folders').`nClick Scan my music to start."
        $ui.BtnWelcome.Content = 'Scan my music'; $ui.BtnWelcome.Tag = 'scan'
        $ui.PanelWelcome.Visibility = $(if ($script:ScanJob -and -not $script:ScanJob.Finished) { 'Collapsed' } else { 'Visible' })
    } elseif (-not $rows.Count) {
        $ui.TxtLibEmpty.Text = 'Nothing matches your search.'
        $ui.TxtLibEmpty.Visibility = 'Visible'
    }
    Update-Buttons
}

function Update-Buttons {
    $ui = $script:UI
    $libPicked = @($ui.GridLib.SelectedItems).Count
    $mixPicked = @($ui.LstMix.SelectedItems).Count
    $n = $script:Mix.Count
    $copying = Test-Copying
    $ui.BtnAdd.IsEnabled = $libPicked -gt 0
    $ui.TxtLibPicked.Text = if ($libPicked -gt 1) { "$libPicked chosen" } else { '' }
    $ui.BtnPlayLib.IsEnabled = $libPicked -eq 1 -or ($script:Playing -and $script:PlayingFrom -eq 'lib')
    $ui.BtnPlayMix.IsEnabled = $mixPicked -eq 1 -or ($script:Playing -and $script:PlayingFrom -eq 'mix')
    $ui.BtnUp.IsEnabled = $mixPicked -gt 0 -and -not $copying
    $ui.BtnDown.IsEnabled = $mixPicked -gt 0 -and -not $copying
    $ui.BtnRemove.IsEnabled = $mixPicked -gt 0 -and -not $copying
    $ui.BtnShuffle.IsEnabled = $n -gt 1 -and -not $copying
    $ui.BtnClearMix.IsEnabled = $n -gt 0 -and -not $copying
    $ui.BtnUndo.IsEnabled = $null -ne $script:Undo -and -not $copying
    $ui.MnuSave.IsEnabled = $n -gt 0
    $ui.MnuOpen.IsEnabled = -not $copying; $ui.MnuImport.IsEnabled = -not $copying
    $ok = @($script:Mix | Where-Object { -not $_.Missing }).Count
    $ui.TxtCopyButton.Text = if ($ok) { 'Copy ' + (Get-Plural $ok 'song' 'songs') } else { 'Copy' }
    $ui.BtnCopy.IsEnabled = $ok -gt 0 -and -not $copying -and $null -ne (Get-Target)
    $ui.BtnCopy.ToolTip = if (-not (Get-Target)) { 'Choose where to copy to first' } elseif (-not $ok) { 'Add songs to your mix first' } else { 'Copy the mix, numbered, in order' }
    $ui.CmbTarget.IsEnabled = -not $copying
    $ui.TxtOwnFolder.Text = 'Put the mix in its own folder ("{0}")' -f (Get-MixFolderName)
}

function Get-MixSelection {
    <# The chosen mix songs, in mix order. #>
    $sel = @($script:UI.LstMix.SelectedItems)
    return @($script:Mix | Where-Object { $sel -contains $_ })
}

function Move-MixSongs([int]$By) {
    $sel = Get-MixSelection
    if (-not $sel.Count) { return }
    $idx = @($sel | ForEach-Object { $script:Mix.IndexOf($_) })
    if ($By -lt 0 -and $idx[0] -eq 0) { return }
    if ($By -gt 0 -and $idx[-1] -eq $script:Mix.Count - 1) { return }
    $order = if ($By -lt 0) { $idx } else { [array]::Reverse($idx); $idx }
    foreach ($i in $order) { $script:Mix.Move($i, $i + $By) }
    Update-Mix
    $script:UI.LstMix.SelectedItems.Clear()
    foreach ($it in $sel) { [void]$script:UI.LstMix.SelectedItems.Add($it) }
    $script:UI.LstMix.ScrollIntoView($sel[$(if ($By -lt 0) { 0 } else { -1 })])
}

function Remove-MixSongs {
    $sel = Get-MixSelection
    if (-not $sel.Count) { return }
    Save-Undo
    $first = $script:Mix.IndexOf($sel[0])
    foreach ($it in $sel) { [void]$script:Mix.Remove($it) }
    Update-Mix
    if ($script:Mix.Count) { $script:UI.LstMix.SelectedIndex = [Math]::Min($first, $script:Mix.Count - 1) }
    Set-Status ('Took {0} out of the mix. Undo puts {1} back.' -f (Get-Plural $sel.Count 'song' 'songs'), $(if ($sel.Count -eq 1) { 'it' } else { 'them' }))
}

function Clear-Mix {
    if (-not $script:Mix.Count) { return }
    if (-not (Show-AppMessage ('Take all {0} out of the mix? Undo puts them back.' -f (Get-Plural $script:Mix.Count 'song' 'songs')) -YesText 'Clear mix' -NoText 'Cancel')) { return }
    Save-Undo
    $script:Mix.Clear()
    Update-Mix
    Set-Status 'The mix is empty. Undo puts the songs back.'
}

function Invoke-Shuffle {
    if ($script:Mix.Count -lt 2) { return }
    Save-Undo
    $items = @($script:Mix) | Sort-Object { Get-Random }
    $script:Mix.Clear()
    foreach ($it in $items) { $script:Mix.Add($it) }
    Update-Mix
    Set-Status 'Shuffled. Undo puts the mix back in its old order.'
}

function Add-LibrarySelection([int]$Index = -1) {
    $grid = $script:UI.GridLib
    $sel = @($grid.SelectedItems)
    if (-not $sel.Count) { return }
    # In the order they're shown on the left, not the order they were clicked.
    $ordered = @($grid.Items | Where-Object { $sel -contains $_ })
    $n = Add-ToMix $ordered $Index
    $dupes = @($ordered | Where-Object { $_.InMix }).Count - $n
    Set-Status ('Added {0} to the mix.' -f (Get-Plural $n 'song' 'songs'))
    [void]$dupes
}

# ---------------------------------------------------------------------------
#  Play (here in the app; click only)
# ---------------------------------------------------------------------------
function Stop-Preview {
    if ($script:Player) { try { $script:Player.Stop(); $script:Player.Close() } catch { Write-Verbose 'stop' } }
    $script:Playing = $null; $script:PlayingFrom = ''
    $ui = $script:UI
    $ui.TxtPlayLib.Text = 'Play'; $ui.IcoPlayLib.Text = [string][char]0xE768
    $ui.TxtPlayMix.Text = 'Play'; $ui.IcoPlayMix.Text = [string][char]0xE768
    Update-Buttons
}

function Invoke-Preview([string]$From) {
    $ui = $script:UI
    if ($script:Playing -and $script:PlayingFrom -eq $From) { Stop-Preview; Set-Status 'Stopped.'; return }
    $t = if ($From -eq 'lib') { $ui.GridLib.SelectedItem } else { $i = $ui.LstMix.SelectedItem; if ($i) { $i.Track } }
    if (-not $t) { return }
    Stop-Preview
    if (-not (Test-Path -LiteralPath $t.Path)) { Set-Status "Can't find $($t.Path) (moved, renamed, or on a drive that isn't connected?)." 'Warn'; return }
    if (-not $script:Player) {
        $script:Player = New-Object Windows.Media.MediaPlayer
        $script:Player.Add_MediaEnded({ Stop-Preview })
        $script:Player.Add_MediaFailed({
                $p = $script:Playing
                Stop-Preview
                if ($p) {
                    try { Start-Process -FilePath $p.Path; Set-Status "$($p.Display) can't be played here, so it opened in your usual music player." }
                    catch { Set-Status "Windows couldn't play it: $($_.Exception.Message)" 'Bad' }
                }
            })
    }
    $script:Playing = $t; $script:PlayingFrom = $From
    $script:Player.Open([Uri]$t.Path)
    $script:Player.Volume = 0.8
    $script:Player.Play()
    if ($From -eq 'lib') { $ui.TxtPlayLib.Text = 'Stop'; $ui.IcoPlayLib.Text = [string][char]0xE71A } else { $ui.TxtPlayMix.Text = 'Stop'; $ui.IcoPlayMix.Text = [string][char]0xE71A }
    Set-Status "Playing $($t.ArtistTitle). Click Stop to stop."
    Update-Buttons
}

# ---------------------------------------------------------------------------
#  Scan my music
# ---------------------------------------------------------------------------
function Start-Scan {
    if ($script:ScanJob -and -not $script:ScanJob.Finished) { return }
    $folders = @(Get-Folders)
    if (-not $folders.Count) {
        if (-not (Show-FoldersForm)) { return }
        $folders = @(Get-Folders)
        if (-not $folders.Count) { return }
    }
    $here = @($folders | Where-Object { Test-Path -LiteralPath $_ })
    $gone = @($folders | Where-Object { $here -notcontains $_ })
    if (-not $here.Count) { Set-Status "None of your music folders can be found ($($gone -join ', ')). Is the drive connected?" 'Bad'; return }
    $job = New-Object MixCd.ScanJob
    $job.Folders = [string[]]$here
    $job.CachePath = $script:CachePath
    $script:ScanJob = $job
    $script:ScanMissing = $gone
    $job.Start()
    $script:UI.BtnScan.IsEnabled = $false
    $script:UI.PanelBusy.Visibility = 'Visible'; $script:UI.BarBusy.IsIndeterminate = $true
    $script:UI.PanelWelcome.Visibility = 'Collapsed'
    Set-Status 'Looking for music files...'
    Write-AppLog "Scan started: $($here.Count) folders"
}

function Set-LibraryTracks($Tracks) {
    $script:Library.SetTracks($Tracks)
    $script:ByPath = $script:Library.ByPath()
    # Songs already in the mix use the library's copy of themselves, so the ticks line up.
    for ($i = 0; $i -lt $script:Mix.Count; $i++) {
        $t = $null
        if ($script:ByPath.TryGetValue($script:Mix[$i].Track.Path, [ref]$t) -and -not [object]::ReferenceEquals($t, $script:Mix[$i].Track)) {
            $sel = $script:UI.LstMix.SelectedItems.Contains($script:Mix[$i])
            $script:Mix[$i] = New-Object MixCd.MixItem $t
            if ($sel) { [void]$script:UI.LstMix.SelectedItems.Add($script:Mix[$i]) }
        }
    }
    Update-Mix
    Update-View
}

function Watch-Scan {
    $job = $script:ScanJob
    if (-not $job) { return }
    $ui = $script:UI
    if (-not $job.Finished) {
        if ($job.Listing) { Set-Status ('Looking for music files... {0:N0} found' -f $job.Total) }
        else {
            $ui.BarBusy.IsIndeterminate = $false
            $ui.BarBusy.Value = $(if ($job.Total) { 100.0 * $job.Done / $job.Total } else { 0 })
            Set-Status ('Reading your music: {0:N0} of {1:N0} ({2:N0} new or changed)' -f $job.Done, $job.Total, $job.Fresh)
        }
        return
    }
    $script:ScanJob = $null
    $ui.BtnScan.IsEnabled = $true; $ui.PanelBusy.Visibility = 'Collapsed'
    if ($job.Cancel) { Set-Status 'Scan stopped. Showing what was found before.' 'Warn'; Update-View; return }
    if (-not $job.Result) { Set-Status "The scan didn't finish: $($job.Error)" 'Bad'; Write-AppLog "Scan failed: $($job.Error)"; Update-View; return }
    Set-LibraryTracks $job.Result
    $script:Settings.LastScan = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    Save-AppSetting
    $secs = [int]((Get-Date) - $job.Started).TotalSeconds
    $msg = 'Found {0}. {1:N0} new or changed, read in {2}s.' -f (Get-Plural $job.Result.Count 'song' 'songs'), $job.Fresh, $secs
    if ($script:ScanMissing.Count) { $msg += " Not found (left out): $($script:ScanMissing -join ', ')." }
    if ($job.Error) { $msg += " $($job.Error)" }
    Set-Status $msg $(if ($script:ScanMissing.Count -or $job.Error) { 'Warn' } else { 'Good' })
    Write-AppLog "Scan done: $($job.Result.Count) files, $($job.Fresh) read, $secs s. $($job.Error)"
}

# ---------------------------------------------------------------------------
#  Save, open and import
# ---------------------------------------------------------------------------
function Get-MixStartFolder {
    if ($script:Settings.MixDir -and (Test-Path -LiteralPath $script:Settings.MixDir)) { return $script:Settings.MixDir }
    return [Environment]::GetFolderPath('MyDocuments')
}

function Save-MixFile([string]$Path) {
    if (-not $script:Mix.Count) { return }
    if (-not $Path) {
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title = 'Save the mix'
        $dlg.Filter = 'Mix file (*.json)|*.json|Playlist for other programs (*.m3u8)|*.m3u8'
        $dlg.InitialDirectory = Get-MixStartFolder
        $dlg.FileName = (Get-MixFolderName) + '.json'
        $dlg.OverwritePrompt = $true
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $Path = $dlg.FileName
    }
    $text = if ([IO.Path]::GetExtension($Path) -ieq '.m3u8') { [MixCd.Playlists]::M3u8($script:Mix, $script:UI.TxtMixName.Text, $false) } else { [MixCd.Playlists]::MixJson($script:Mix, $script:UI.TxtMixName.Text) }
    [IO.File]::WriteAllText($Path, $text, (New-Object Text.UTF8Encoding($false)))
    $script:Settings.MixDir = Split-Path -Parent $Path; Save-AppSetting
    Set-Status "Saved the mix as $Path." 'Good'
    Write-AppLog "Mix saved: $Path"
}

function Import-MixFile {
    <# Opens a mix or playlist: -Replace puts it in place of the mix (Open mix), else it's added to the end (Import playlist). #>
    param([string]$Path, [switch]$Replace)
    if (-not $Path) {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = if ($Replace) { 'Open a mix' } else { 'Import a playlist' }
        $dlg.Filter = if ($Replace) { 'Mixes and playlists|*.json;*.m3u8;*.m3u;*.pls;*.wpl|All files|*.*' } else { 'Playlists|*.m3u;*.m3u8;*.pls;*.wpl;*.json|All files|*.*' }
        $dlg.InitialDirectory = Get-MixStartFolder
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $Path = $dlg.FileName
    }
    $name = ''
    try { $paths = [MixCd.Playlists]::Read($Path, [ref]$name) }
    catch { Set-Status "That file couldn't be read as a mix or playlist: $($_.Exception.Message)" 'Bad'; return }
    $paths = @($paths | Where-Object { [MixCd.Tags]::IsMusic($_) })
    if (-not $paths.Count) { Set-Status "$([IO.Path]::GetFileName($Path)) has no music files in it." 'Warn'; return }
    if ($Replace -and $script:Mix.Count) {
        if (-not (Show-AppMessage ('Open {0} in place of the {1} in your mix now? Undo puts your mix back.' -f [IO.Path]::GetFileName($Path), (Get-Plural $script:Mix.Count 'song' 'songs')) -YesText 'Open it' -NoText 'Cancel')) { return }
    }
    Save-Undo
    if ($Replace) {
        $script:Mix.Clear()
        $script:UI.TxtMixName.Text = $(if ($name) { $name } else { [IO.Path]::GetFileNameWithoutExtension($Path) })
    }
    $tracks = foreach ($p in $paths) { Get-Track $p }
    [void](Add-ToMix @($tracks))
    $missing = @($script:Mix | Where-Object { $_.Missing }).Count
    $script:Settings.MixDir = Split-Path -Parent $Path; Save-AppSetting
    $what = if ($Replace) { 'Opened' } else { 'Added' }
    $msg = '{0} {1} from {2}.' -f $what, (Get-Plural $paths.Count 'song' 'songs'), [IO.Path]::GetFileName($Path)
    if ($missing) { $msg += " $(Get-Plural $missing 'song' 'songs') can't be found (shown as File not found); they'll be left out when copying." }
    Set-Status $msg $(if ($missing) { 'Warn' } else { 'Good' })
}

# ---------------------------------------------------------------------------
#  Drag and drop: songs from the left, songs within the mix, files from File Explorer
# ---------------------------------------------------------------------------
function Get-DropIndex($e) {
    <# Where in the mix something was dropped: before the song under the mouse (after it, on its lower half). #>
    $lst = $script:UI.LstMix
    $d = $e.OriginalSource
    while ($d -and -not ($d -is [Windows.Controls.ListBoxItem])) {
        if ($d -is [Windows.Controls.ListBox]) { break }
        $d = [Windows.Media.VisualTreeHelper]::GetParent($d)
    }
    if ($d -is [Windows.Controls.ListBoxItem]) {
        $i = $lst.ItemContainerGenerator.IndexFromContainer($d)
        if ($i -ge 0) {
            if ($e.GetPosition($d).Y -gt $d.ActualHeight / 2) { $i++ }
            return $i
        }
    }
    return -1
}

function Invoke-MixDrop($e) {
    $data = $e.Data
    $at = Get-DropIndex $e
    if ($data.GetDataPresent('MixCdMove')) {
        $it = $data.GetData('MixCdMove')
        $from = $script:Mix.IndexOf($it)
        if ($from -lt 0) { return }
        if ($at -lt 0) { $at = $script:Mix.Count }
        if ($at -gt $from) { $at-- }
        if ($at -ne $from) { $script:Mix.Move($from, $at); Update-Mix; $script:UI.LstMix.SelectedItem = $it }
        return
    }
    if ($data.GetDataPresent('MixCdTracks')) { Add-LibrarySelection $at; return }
    if ($data.GetDataPresent([Windows.DataFormats]::FileDrop)) {
        $dropped = @($data.GetData([Windows.DataFormats]::FileDrop))
        $lists = @($dropped | Where-Object { [IO.Path]::GetExtension($_).ToLowerInvariant() -in [MixCd.Playlists]::Kinds -and (Test-Path -LiteralPath $_ -PathType Leaf) })
        foreach ($l in $lists) { Import-MixFile -Path $l }
        $files = Get-MusicFiles @($dropped | Where-Object { $lists -notcontains $_ })
        if ($files.Count -gt 3000) {
            if (-not (Show-AppMessage ('That is {0:N0} music files. Add them all to the mix?' -f $files.Count) -YesText 'Add them' -NoText 'Cancel')) { return }
        }
        if ($files.Count) {
            Set-Status ('Reading {0}...' -f (Get-Plural $files.Count 'file' 'files'))
            $script:Window.Dispatcher.Invoke([Action] {}, 'Render')
            $tracks = foreach ($p in $files) { Get-Track $p }
            $n = Add-ToMix @($tracks) $at
            Set-Status ('Added {0} from File Explorer.' -f (Get-Plural $n 'song' 'songs')) 'Good'
        } elseif (-not $lists.Count) { Set-Status 'No music files in what was dropped (MP3, M4A, FLAC, WMA, WAV or OGG).' 'Warn' }
    }
}

# ---------------------------------------------------------------------------
#  Copy
# ---------------------------------------------------------------------------
function Start-Copy {
    if (Test-Copying) { return }
    $ui = $script:UI
    $target = Get-Target
    if (-not $target) { Set-Status 'Choose where to copy to first.' 'Warn'; $ui.CmbTarget.IsDropDownOpen = $true; return }
    if (-not (Test-Path -LiteralPath $target.Path)) {
        [void](Show-AppMessage "$($target.Path) can't be found. If it's a USB stick, is it still plugged in?")
        Update-Targets; return
    }
    Stop-Preview
    Update-Mix
    $dest = $target.Path
    if ($ui.ChkOwnFolder.IsChecked) { $dest = Join-Path $dest (Get-MixFolderName) }
    $items = @($script:Mix)
    $missing = @($items | Where-Object { $_.Missing })
    $todo = @($items | Where-Object { -not $_.Missing })
    if (-not $todo.Count) { Set-Status "None of the songs in the mix can be found." 'Bad'; return }
    if ($missing.Count) {
        $names = ($missing | Select-Object -First 5 | ForEach-Object { "  $($_.Number)  $($_.Track.ArtistTitle)" }) -join "`n"
        if ($missing.Count -gt 5) { $names += "`n  and $($missing.Count - 5) more" }
        if (-not (Show-AppMessage ("{0} can't be found (moved, renamed, or on a drive that isn't connected):`n{1}`n`nCopy the other {2}? They keep the numbers they have now." -f (Get-Plural $missing.Count 'song' 'songs'), $names, (Get-Plural $todo.Count 'song' 'songs')) -YesText 'Copy the others' -NoText 'Cancel')) { return }
    }
    $playlist = ''
    if ($ui.ChkPlaylist.IsChecked) { $playlist = Join-Path $dest ((Get-MixFolderName) + '.m3u8') }
    $targets = @($todo | ForEach-Object { Join-Path $dest $_.CopyName })

    # What's there already: files with the same names, and other music files.
    $clash = @(); [long]$clashBytes = 0
    foreach ($t in @($targets) + @($playlist | Where-Object { $_ })) { if ([IO.File]::Exists($t)) { $clash += $t; $clashBytes += (New-Object IO.FileInfo $t).Length } }
    $skip = $false
    if ($clash.Count) {
        $names = ($clash | Select-Object -First 5 | ForEach-Object { '  ' + [IO.Path]::GetFileName($_) }) -join "`n"
        if ($clash.Count -gt 5) { $names += "`n  and $($clash.Count - 5) more" }
        [void](Show-AppMessage ("{0} with the same names {1} already in {2}:`n{3}`n`nReplace them with the songs from your mix, or skip them and keep the ones there?" -f (Get-Plural $clash.Count 'file' 'files'), $(if ($clash.Count -eq 1) { 'is' } else { 'are' }), $dest, $names) -YesText 'Replace them' -AltText 'Skip them' -NoText 'Cancel')
        if ($script:MsgChoice -eq 'no') { return }
        $skip = $script:MsgChoice -eq 'alt'
    }
    if (Test-Path -LiteralPath $dest) {
        $names = @($targets | ForEach-Object { [IO.Path]::GetFileName($_) })   # by name: the folder may be written as a short (8.3) path
        $others = @(Get-ChildItem -LiteralPath $dest -File -ErrorAction SilentlyContinue | Where-Object { [MixCd.Tags]::IsMusic($_.Name) -and $names -notcontains $_.Name })
        if ($others.Count) {
            $what = if ($others.Count -eq 1) { "1 other music file that isn't in this mix (from an earlier mix?). It's left as it is, so it will play too" }
                    else { "$($others.Count) other music files that aren't in this mix (from an earlier mix?). They're left as they are, so they will play too" }
            if (-not (Show-AppMessage "$dest already has $what.`n`nCopy the mix there anyway?" -YesText 'Copy anyway' -NoText 'Cancel')) { return }
        }
    }

    # Room for it?
    [long]$need = 0
    for ($i = 0; $i -lt $todo.Count; $i++) {
        $exists = [IO.File]::Exists($targets[$i])
        if ($exists -and $skip) { continue }
        $need += $todo[$i].Track.Size
        if ($exists) { $need -= (New-Object IO.FileInfo $targets[$i]).Length }
    }
    $free = Get-FreeSpace $target.Path
    if ($free -ge 0 -and $need + 1MB -gt $free) {
        [void](Show-AppMessage ("There isn't enough room: the mix needs {0} and there's {1} free. Take some songs out of the mix, or choose somewhere else to copy to. Nothing was copied." -f [MixCd.Text]::Size($need), [MixCd.Text]::Size($free)))
        return
    }

    $job = New-Object MixCd.CopyJob
    $job.Folder = $dest
    for ($i = 0; $i -lt $todo.Count; $i++) { $job.Add($todo[$i].Track.Path, $targets[$i], ($skip -and [IO.File]::Exists($targets[$i]))) }
    if ($playlist -and -not ($skip -and [IO.File]::Exists($playlist))) {
        $job.PlaylistPath = $playlist
        $job.PlaylistText = [MixCd.Playlists]::M3u8([Collections.Generic.List[MixCd.MixItem]]$todo, $ui.TxtMixName.Text, $true)
    }
    $script:CopyJob = $job
    $script:CopyTarget = $target
    $job.Start()
    $ui.PanelCopying.Visibility = 'Visible'; $ui.BtnOpenDest.Visibility = 'Collapsed'; $ui.BtnEject.Visibility = 'Collapsed'
    $ui.BarCopy.Value = 0; $ui.TxtCopy.Text = 'Starting...'
    Update-Buttons
    Set-Status "Copying $(Get-Plural $todo.Count 'song' 'songs') to $dest..."
    Write-AppLog "Copy started: $($todo.Count) songs to $dest"
}

function Watch-Copy {
    $job = $script:CopyJob
    if (-not $job) { return }
    $ui = $script:UI
    if (-not $job.Finished) {
        $ui.BarCopy.Value = if ($job.TotalBytes -gt 0) { 100.0 * $job.DoneBytes / $job.TotalBytes } else { 0 }
        $ui.TxtCopy.Text = '{0} of {1}: {2}' -f ($job.Index + 1), $job.Sources.Count, $job.Current
        return
    }
    $script:CopyJob = $null
    $ui.PanelCopying.Visibility = 'Collapsed'
    $script:CopyDone = $job.Folder
    $ui.BtnOpenDest.Visibility = if (Test-Path -LiteralPath $job.Folder) { 'Visible' } else { 'Collapsed' }
    $ui.BtnEject.Visibility = if ($script:CopyTarget.Kind -eq 'drive' -and $script:CopyTarget.Drive.Removable) { 'Visible' } else { 'Collapsed' }
    $secs = [int]((Get-Date) - $job.Started).TotalSeconds
    $time = if ($secs -ge 60) { '{0}m {1}s' -f [int][Math]::Floor($secs / 60), ($secs % 60) } elseif ($secs -lt 1) { 'under a second' } else { "${secs}s" }
    $shown = $job.Folder
    if ($script:CopyTarget.Kind -eq 'drive' -and $script:CopyTarget.Drive.Fake) { $shown = 'F:\' + $shown.Substring($script:CopyTarget.Drive.Root.Length).TrimStart('\') }   # the test stick is shown as F:, like a real one
    $msg = if ($job.Cancel) { 'Stopped. {0} copied to {1} before you cancelled.' -f (Get-Plural $job.Copied 'song was' 'songs were'), $shown }
           else { 'Copied {0} to {1} ({2}) in {3}.' -f (Get-Plural $job.Copied 'song' 'songs'), $shown, [MixCd.Text]::Size($job.DoneBytes), $time }
    if ($job.Skipped) { $msg += " $(Get-Plural $job.Skipped 'file was' 'files were') already there and kept." }
    if ($job.PlaylistPath -and -not $job.Cancel -and -not $job.Error) { $msg += ' Playlist added.' }
    $tone = 'Good'
    if ($job.Failed.Count) { $msg += " $(Get-Plural $job.Failed.Count "song couldn't" "songs couldn't") be copied: $($job.Failed -join '; ')"; $tone = 'Bad' }
    if ($job.Error) { $msg += " $($job.Error)"; $tone = 'Bad' }
    if ($job.Cancel -and $tone -eq 'Good') { $tone = 'Warn' }
    Set-Status $msg $tone
    Write-AppLog "Copy done: $($job.Copied) copied, $($job.Skipped) kept, $($job.Failed.Count) failed, cancelled $($job.Cancel), $secs s. $($job.Error) $($job.Failed -join '; ')"
    Save-CurrentMix
    Update-Targets
}

function Invoke-Eject {
    $t = $script:CopyTarget
    if (-not $t -or $t.Kind -ne 'drive') { return }
    if ($t.Drive.Fake) { Set-Status 'Ejected (test stick).'; $script:UI.BtnEject.Visibility = 'Collapsed'; return }
    $root = $t.Path
    try {
        $item = (New-Object -ComObject Shell.Application).Namespace(17).ParseName($root.TrimEnd('\'))
        if (-not $item) { Set-Status "$root isn't there any more." 'Warn'; Update-Targets; return }
        $item.InvokeVerb('Eject')
        Start-Sleep -Milliseconds 1500
        if (Test-Path -LiteralPath $root) { Set-Status "Windows didn't eject $root yet. Close any windows using the stick and try again, or use Safely Remove Hardware." 'Warn' }
        else { Set-Status "It's safe to take out $(Get-DriveText $t.Drive)." 'Good'; $script:UI.BtnEject.Visibility = 'Collapsed'; $script:UI.BtnOpenDest.Visibility = 'Collapsed' }
    } catch { Set-Status "Couldn't eject: $($_.Exception.Message)" 'Bad' }
    Update-Targets
}
#endregion SCREEN

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $ui = @{}
    foreach ($n in 'BtnFolders', 'BtnScan', 'BtnSettings', 'BtnHelp', 'BtnAbout', 'ImgLogo', 'TxtCounts', 'PanelBusy', 'BarBusy', 'BtnCancelScan', 'TxtStatus',
                   'CmbTarget', 'ChkOwnFolder', 'TxtOwnFolder', 'ChkPlaylist', 'PanelCopying', 'BarCopy', 'TxtCopy', 'BtnCancelCopy', 'BtnOpenDest', 'BtnEject', 'BtnCopy', 'TxtCopyButton',
                   'TxtLibCount', 'BtnClearSearch', 'TxtSearch', 'TxtSearchHint', 'TxtLibPicked', 'BtnAdd', 'BtnPlayLib', 'IcoPlayLib', 'TxtPlayLib', 'GridLib',
                   'PanelWelcome', 'ImgBig', 'TxtWelcome', 'BtnWelcome', 'TxtLibEmpty',
                   'TxtMixCount', 'BtnClearName', 'TxtMixName', 'TxtNameHint', 'TxtTotals', 'TxtFill', 'BarFill', 'TxtCdLine',
                   'BtnUp', 'BtnDown', 'BtnRemove', 'BtnPlayMix', 'IcoPlayMix', 'TxtPlayMix', 'BtnShuffle', 'BtnUndo', 'BtnClearMix', 'BtnMixMenu', 'MnuMix', 'MnuSave', 'MnuOpen', 'MnuImport',
                   'LstMix', 'PanelMixEmpty') {
        $ui[$n] = $window.FindName($n)
        if (-not $ui[$n]) { throw "The window has no $n." }
    }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Mix-CD-USB-Builder.png'
    $ui.ImgBig.Source = $ui.ImgLogo.Source
    $ui.LstMix.ItemsSource = $script:Mix
    $ui.ChkOwnFolder.IsChecked = [bool]$script:Settings.OwnFolder
    $ui.ChkPlaylist.IsChecked = [bool]$script:Settings.Playlist
    $script:ScanMissing = @(); $script:Playing = $null; $script:PlayingFrom = ''

    # The mix is saved a moment after each change, so it's there next time.
    $script:SaveTimer = New-Object Windows.Threading.DispatcherTimer
    $script:SaveTimer.Interval = [TimeSpan]::FromMilliseconds(1200)
    $script:SaveTimer.Add_Tick({ $this.Stop(); Save-CurrentMix })

    # Where the window was last (kept on screen).
    if ($script:Settings.Window -match '^(-?\d+),(-?\d+),(\d+),(\d+),([01])$') {
        $l = [double]$Matches[1]; $t = [double]$Matches[2]; $wd = [double]$Matches[3]; $ht = [double]$Matches[4]
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        $vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        if ($wd -ge $window.MinWidth -and $ht -ge $window.MinHeight -and $l + 100 -lt $vl + $vw -and $t + 50 -lt $vt + $vh -and $l + $wd -gt $vl + 100 -and $t -ge $vt - 10) {
            $window.WindowStartupLocation = 'Manual'
            $window.Left = $l; $window.Top = $t; $window.Width = [Math]::Min($wd, $vw); $window.Height = [Math]::Min($ht, $vh)
            if ($Matches[5] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }

    # Search and mix name, each with its Clear button.
    $script:SearchTimer = New-Object Windows.Threading.DispatcherTimer
    $script:SearchTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:SearchTimer.Add_Tick({ $this.Stop(); Invoke-Safely { Update-View } })
    $ui.TxtSearch.Add_TextChanged({
            $has = [bool]$ui.TxtSearch.Text
            $ui.TxtSearchHint.Visibility = $(if ($has) { 'Collapsed' } else { 'Visible' })
            $ui.BtnClearSearch.IsEnabled = $has
            $script:SearchTimer.Stop(); $script:SearchTimer.Start()
        })
    $ui.TxtSearch.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true } elseif ($e.Key -eq 'Down' -and $ui.GridLib.Items.Count) { $ui.GridLib.SelectedIndex = 0; [void]$ui.GridLib.Focus(); $e.Handled = $true } })
    $ui.BtnClearSearch.Add_Click({ $ui.TxtSearch.Clear(); [void]$ui.TxtSearch.Focus() })
    $ui.TxtMixName.Add_TextChanged({
            $has = [bool]$ui.TxtMixName.Text
            $ui.TxtNameHint.Visibility = $(if ($has) { 'Collapsed' } else { 'Visible' })
            $ui.BtnClearName.IsEnabled = $has
            Update-Buttons
            $script:SaveTimer.Stop(); $script:SaveTimer.Start()
        })
    $ui.TxtMixName.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true } })
    $ui.BtnClearName.Add_Click({ $ui.TxtMixName.Clear(); [void]$ui.TxtMixName.Focus() })

    # Top buttons.
    $ui.BtnFolders.Add_Click({ Invoke-Safely { if (Show-FoldersForm) { Set-LibraryTracks ([MixCd.Cache]::Pick([MixCd.Cache]::Load($script:CachePath), [string[]]@(Get-Folders))); Set-Status 'Music folders changed. Click Scan my music to read them.' } } })
    $ui.BtnScan.Add_Click({ Invoke-Safely { Start-Scan } })
    $ui.BtnWelcome.Add_Click({ Invoke-Safely { if ($ui.BtnWelcome.Tag -eq 'folders') { if (Show-FoldersForm) { Update-View; if (@(Get-Folders).Count) { Start-Scan } } } else { Start-Scan } } })
    $ui.BtnCancelScan.Add_Click({ if ($script:ScanJob) { $script:ScanJob.Cancel = $true; Set-Status 'Stopping the scan...' } })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    # Your music.
    $ui.GridLib.Add_SelectionChanged({ Invoke-Safely { Update-Buttons } })
    $ui.GridLib.Add_MouseDoubleClick({
            param($s, $e)
            $row = [Windows.Media.VisualTreeHelper]::GetParent($e.OriginalSource)
            while ($row -and -not ($row -is [Windows.Controls.DataGridRow])) { if ($row -is [Windows.Controls.Primitives.DataGridColumnHeader]) { return }; $row = [Windows.Media.VisualTreeHelper]::GetParent($row) }
            if ($row) { Invoke-Safely { Add-LibrarySelection } }
        })
    $ui.GridLib.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Return' -and $ui.GridLib.SelectedItems.Count) { $e.Handled = $true; Invoke-Safely { Add-LibrarySelection } } })
    $ui.GridLib.Add_PreviewMouseLeftButtonDown({
            param($s, $e)
            $script:DragFrom = $null
            $d = $e.OriginalSource
            while ($d -and -not ($d -is [Windows.Controls.DataGridRow])) { if ($d -is [Windows.Controls.Primitives.ScrollBar] -or $d -is [Windows.Controls.Primitives.DataGridColumnHeader]) { return }; $d = [Windows.Media.VisualTreeHelper]::GetParent($d) }
            if ($d) { $script:DragFrom = 'lib'; $script:DragStart = $e.GetPosition($null) }
        })
    $ui.GridLib.Add_MouseMove({
            param($s, $e)
            if ($script:DragFrom -ne 'lib' -or $e.LeftButton -ne 'Pressed') { return }
            $p = $e.GetPosition($null)
            if ([Math]::Abs($p.X - $script:DragStart.X) -lt [Windows.SystemParameters]::MinimumHorizontalDragDistance -and [Math]::Abs($p.Y - $script:DragStart.Y) -lt [Windows.SystemParameters]::MinimumVerticalDragDistance) { return }
            $script:DragFrom = $null
            if ($ui.GridLib.SelectedItems.Count) { [void][Windows.DragDrop]::DoDragDrop($ui.GridLib, (New-Object Windows.DataObject 'MixCdTracks', 'lib'), 'Copy') }
        })
    $ui.BtnAdd.Add_Click({ Invoke-Safely { Add-LibrarySelection } })
    $ui.BtnPlayLib.Add_Click({ Invoke-Safely { Invoke-Preview 'lib' } })

    # Your mix.
    $ui.LstMix.Add_SelectionChanged({ Invoke-Safely { Update-Buttons } })
    $ui.LstMix.Add_PreviewKeyDown({
            param($s, $e)
            $ctrl = [Windows.Input.Keyboard]::Modifiers -eq 'Control'
            if ($e.Key -eq 'Delete') { $e.Handled = $true; Invoke-Safely { Remove-MixSongs } }
            elseif ($ctrl -and $e.Key -eq 'Up') { $e.Handled = $true; Invoke-Safely { Move-MixSongs -1 } }
            elseif ($ctrl -and $e.Key -eq 'Down') { $e.Handled = $true; Invoke-Safely { Move-MixSongs 1 } }
        })
    $ui.LstMix.Add_PreviewMouseLeftButtonDown({
            param($s, $e)
            $script:DragFrom = $null; $script:DragItem = $null
            if ([Windows.Input.Keyboard]::Modifiers -ne 'None') { return }
            $d = $e.OriginalSource
            while ($d -and -not ($d -is [Windows.Controls.ListBoxItem])) { if ($d -is [Windows.Controls.Primitives.ScrollBar]) { return }; $d = [Windows.Media.VisualTreeHelper]::GetParent($d) }
            if ($d) { $script:DragFrom = 'mix'; $script:DragItem = $d.DataContext; $script:DragStart = $e.GetPosition($null) }
        })
    $ui.LstMix.Add_MouseMove({
            param($s, $e)
            if ($script:DragFrom -ne 'mix' -or $e.LeftButton -ne 'Pressed' -or (Test-Copying)) { return }
            $p = $e.GetPosition($null)
            if ([Math]::Abs($p.X - $script:DragStart.X) -lt [Windows.SystemParameters]::MinimumHorizontalDragDistance -and [Math]::Abs($p.Y - $script:DragStart.Y) -lt [Windows.SystemParameters]::MinimumVerticalDragDistance) { return }
            $script:DragFrom = $null
            if ($script:DragItem) { [void][Windows.DragDrop]::DoDragDrop($ui.LstMix, (New-Object Windows.DataObject 'MixCdMove', $script:DragItem), 'Move') }
        })
    $ui.LstMix.Add_DragOver({
            param($s, $e)
            $d = $e.Data
            $e.Effects = if (Test-Copying) { 'None' } elseif ($d.GetDataPresent('MixCdMove')) { 'Move' } elseif ($d.GetDataPresent('MixCdTracks') -or $d.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }
            $e.Handled = $true
        })
    $ui.LstMix.Add_Drop({ param($s, $e) $e.Handled = $true; if (-not (Test-Copying)) { Invoke-Safely { Invoke-MixDrop $e } } })
    # Files dropped anywhere else in the window go on the end of the mix.
    $window.Add_DragOver({ param($s, $e) if (-not $e.Handled) { $e.Effects = if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop) -and -not (Test-Copying)) { 'Copy' } else { 'None' }; $e.Handled = $true } })
    $window.Add_Drop({ param($s, $e) if (-not $e.Handled -and -not (Test-Copying) -and $e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { $e.Handled = $true; Invoke-Safely { Invoke-MixDrop $e } } })

    $ui.BtnUp.Add_Click({ Invoke-Safely { Move-MixSongs -1 } })
    $ui.BtnDown.Add_Click({ Invoke-Safely { Move-MixSongs 1 } })
    $ui.BtnRemove.Add_Click({ Invoke-Safely { Remove-MixSongs } })
    $ui.BtnPlayMix.Add_Click({ Invoke-Safely { Invoke-Preview 'mix' } })
    $ui.BtnShuffle.Add_Click({ Invoke-Safely { Invoke-Shuffle } })
    $ui.BtnUndo.Add_Click({ Invoke-Safely { Restore-Undo } })
    $ui.BtnClearMix.Add_Click({ Invoke-Safely { Clear-Mix } })
    $ui.BtnMixMenu.Add_Click({ $ui.MnuMix.PlacementTarget = $ui.BtnMixMenu; $ui.MnuMix.Placement = 'Top'; $ui.MnuMix.IsOpen = $true })
    $ui.MnuSave.Add_Click({ Invoke-Safely { Save-MixFile } })
    $ui.MnuOpen.Add_Click({ Invoke-Safely { Import-MixFile -Replace } })
    $ui.MnuImport.Add_Click({ Invoke-Safely { Import-MixFile } })

    # Copy to.
    $ui.CmbTarget.Add_SelectionChanged({
            if ($script:Filling) { return }
            Invoke-Safely {
                $i = $ui.CmbTarget.SelectedItem
                if ($i -and $i.Tag -and $i.Tag.Kind -eq 'pick') { Select-TargetFolder; return }
                if ($i -and $i.Tag) { $script:Settings.Target = $i.Tag.Path; Save-AppSetting }
                Update-Fill; Update-Buttons
            }
        })
    $ui.ChkOwnFolder.Add_Click({ $script:Settings.OwnFolder = [bool]$ui.ChkOwnFolder.IsChecked; Save-AppSetting })
    $ui.ChkPlaylist.Add_Click({ $script:Settings.Playlist = [bool]$ui.ChkPlaylist.IsChecked; Save-AppSetting })
    $ui.BtnCopy.Add_Click({ Invoke-Safely { Start-Copy } })
    $ui.BtnCancelCopy.Add_Click({ if ($script:CopyJob) { $script:CopyJob.Cancel = $true; $ui.TxtCopy.Text = 'Stopping...' } })
    $ui.BtnOpenDest.Add_Click({ if ($script:CopyDone -and (Test-Path -LiteralPath $script:CopyDone)) { Start-Process explorer.exe -ArgumentList "`"$script:CopyDone`"" } })
    $ui.BtnEject.Add_Click({ Invoke-Safely { Invoke-Eject } })

    $window.Add_PreviewKeyDown({
            param($s, $e)
            $ctrl = [Windows.Input.Keyboard]::Modifiers -eq 'Control'
            $inBox = $e.OriginalSource -is [Windows.Controls.TextBox]
            if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
            elseif ($ctrl -and $e.Key -eq 'F') { $e.Handled = $true; [void]$ui.TxtSearch.Focus(); $ui.TxtSearch.SelectAll() }
            elseif ($ctrl -and $e.Key -eq 'S') { $e.Handled = $true; Invoke-Safely { Save-MixFile } }
            elseif ($ctrl -and $e.Key -eq 'O' -and -not (Test-Copying)) { $e.Handled = $true; Invoke-Safely { Import-MixFile -Replace } }
            elseif ($ctrl -and $e.Key -eq 'Z' -and -not $inBox -and $script:Undo -and -not (Test-Copying)) { $e.Handled = $true; Invoke-Safely { Restore-Undo } }
        })

    # Background work is checked five times a second; the drive list every two seconds.
    $script:Timer = New-Object Windows.Threading.DispatcherTimer
    $script:Timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:Timer.Add_Tick({ Invoke-Safely { Watch-Scan; Watch-Copy } })
    $script:DriveTimer = New-Object Windows.Threading.DispatcherTimer
    $script:DriveTimer.Interval = [TimeSpan]::FromSeconds(2)
    $script:DriveTimer.Add_Tick({
            Invoke-Safely {
                $sig = Get-DriveSignature
                if ($sig -ne $script:DriveSig -and -not (Test-Copying) -and -not $ui.CmbTarget.IsDropDownOpen) { $script:DriveSig = $sig; Update-Targets }
            }
        })

    $window.Add_ContentRendered({
            Invoke-Safely {
                $folders = [string[]]@(Get-Folders)
                if ($folders.Count -and (Test-Path -LiteralPath $script:CachePath)) {
                    Set-Status 'Loading what was found last time...'
                    $window.Dispatcher.Invoke([Action] {}, 'Render')
                    $script:Library.SetTracks([MixCd.Cache]::Pick([MixCd.Cache]::Load($script:CachePath), $folders))
                    $script:ByPath = $script:Library.ByPath()
                }
                # The mix from last time.
                if (Test-Path -LiteralPath $script:CurrentPath) {
                    try {
                        $name = ''
                        $paths = [MixCd.Playlists]::Read($script:CurrentPath, [ref]$name)
                        foreach ($p in $paths) { $script:Mix.Add((New-Object MixCd.MixItem (Get-Track $p))) }
                        $ui.TxtMixName.Text = $name
                    } catch { Write-AppLog "current-mix.json couldn't be read: $($_.Exception.Message)" }
                }
                $script:DriveSig = Get-DriveSignature
                Update-Targets
                Update-Mix
                Update-View
                if (-not $folders.Count) { Set-Status 'Welcome! Pick the folders your music is in to begin.' }
                elseif ($script:Library.Tracks.Count) { Set-Status "Showing what was found on $($script:Settings.LastScan). Scan my music again after adding music." }
                else { Set-Status 'Click Scan my music to read your music folders.' }
                $script:Timer.Start(); $script:DriveTimer.Start()
            }
        })
    $window.Add_Closing({
            param($s, $e)
            if (Test-Copying) {
                if (-not (Show-AppMessage 'The mix is still being copied. Stop the copy and close? The song being copied is left out; the ones already copied stay.' -YesText 'Stop and close' -NoText 'Keep copying')) { $e.Cancel = $true; return }
                $script:CopyJob.Cancel = $true
                $deadline = (Get-Date).AddSeconds(5)
                while (-not $script:CopyJob.Finished -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
            }
            if ($script:ScanJob) { $script:ScanJob.Cancel = $true }
            Stop-Preview
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0 -and -not [double]::IsInfinity($b.Width)) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
            Save-CurrentMix
            $script:Timer.Stop(); $script:DriveTimer.Stop()
        })
    if ($env:MCB_SELFTEST -and (Test-Path -LiteralPath $env:MCB_SELFTEST)) { . $env:MCB_SELFTEST }   # tests only (tools\Test-Start.ps1, not in the release)
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void](Show-AppMessage "$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath" -Owner $null)
    exit 1
}
