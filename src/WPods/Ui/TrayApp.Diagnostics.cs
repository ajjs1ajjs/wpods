using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using WPods.Core;

namespace WPods.Ui;

internal sealed partial class TrayApp
{
    private static readonly Regex BluetoothAddress = new(
        @"(?i)\b(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}\b|\b[0-9a-f]{12}\b",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex QuotedDeviceName = new(
        "(?i)(\\b(?:device|pair|headset)\\b[^\\\"\\r\\n]{0,96})(?:\\\"[^\\\"\\r\\n]*\\\"|'[^'\\r\\n]*')",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex NearbyModelName = new(
        @"(?i)(\boffer\s+[^\r\n]*?\bcreated\s+\()[^)\r\n]+(\))",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex MixerDeviceId = new(
        @"(?i)(\b(?:picked|unpicked|forgot|source)\s+)[^\r\n]+?(?=:\s|$)",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex UserProfilePath = new(
        @"(?i)(?<=\\Users\\)[^\\\s]+",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);

    private void ExportDiagnostics()
    {
        Log.Flush();
        Thread.Sleep(600);
        using var dialog = new SaveFileDialog
        {
            Title = Text("diagnostics.saveTitle"),
            Filter = "ZIP archive (*.zip)|*.zip",
            FileName = $"WPods-diagnostics-{DateTime.Now:yyyyMMdd-HHmmss}.zip",
            AddExtension = true,
            DefaultExt = "zip",
            OverwritePrompt = true,
        };
        if (dialog.ShowDialog(_main) != DialogResult.OK)
        {
            return;
        }
        try
        {
            string appLogs = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "WPods", "logs");
            string serviceLogs = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "WPods", "logs");
            using var archive = ZipFile.Open(dialog.FileName, ZipArchiveMode.Create);
            AddLogs(archive, appLogs, "app");
            AddLogs(archive, serviceLogs, "service");
            var info = archive.CreateEntry("README.txt");
            using var writer = new StreamWriter(info.Open(), new UTF8Encoding(false));
            writer.WriteLine("WPods diagnostic logs with Bluetooth addresses, quoted device names, and Windows profile names redacted.");
            writer.WriteLine("Settings, pairing keys, and audio are not included.");
            MessageBox.Show(_main, Text("diagnostics.saved"), Text("diagnostics.title"), MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException)
        {
            Log.Error("ui", "diagnostics export failed", e);
            MessageBox.Show(_main, Text("diagnostics.failed"), Text("diagnostics.title"), MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }

    private static void AddLogs(ZipArchive archive, string folder, string source)
    {
        foreach (string file in Directory.Exists(folder) ? Directory.GetFiles(folder, "*.log") : [])
        {
            string text = File.ReadAllText(file);
            text = QuotedDeviceName.Replace(text, "$1\"[device name]\"");
            text = NearbyModelName.Replace(text, "$1[device name]$2");
            text = MixerDeviceId.Replace(text, "$1[device]");
            text = BluetoothAddress.Replace(text, "[Bluetooth address]");
            text = UserProfilePath.Replace(text, "[user]");
            var entry = archive.CreateEntry($"{source}/{Path.GetFileName(file)}", CompressionLevel.Optimal);
            using var writer = new StreamWriter(entry.Open(), new UTF8Encoding(false));
            writer.Write(text);
        }
    }
}
