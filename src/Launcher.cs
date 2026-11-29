using System;
using System.Diagnostics;
using System.IO;
using System.Text;

internal static class Program
{
    private static string Quote(string value)
    {
        return "\"" + value.Replace("\"", "\\\"") + "\"";
    }

    private static string ResolvePowerShell()
    {
        string[] roots = new[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86)
        };
        string[] rels = new[]
        {
            @"Programs\PowerShell\7\pwsh.exe",
            @"PowerShell\7\pwsh.exe",
            @"PowerShell\7\pwsh.exe"
        };
        for (int i = 0; i < roots.Length; i++)
        {
            if (string.IsNullOrEmpty(roots[i])) continue;
            string candidate = Path.Combine(roots[i], rels[i]);
            if (File.Exists(candidate)) return candidate;
        }
        string pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (string dir in pathEnv.Split(';'))
        {
            string trimmed = dir.Trim().Trim('"');
            if (string.IsNullOrEmpty(trimmed)) continue;
            try
            {
                string candidate = Path.Combine(trimmed, "pwsh.exe");
                if (File.Exists(candidate)) return candidate;
            }
            catch { }
        }
        return "powershell.exe";
    }

    [STAThread]
    private static int Main(string[] args)
    {
        string baseDir = AppDomain.CurrentDomain.BaseDirectory;
        string scriptPath = Path.Combine(baseDir, "api_provider_switcher.ps1");
        string logPath = Path.Combine(baseDir, "last_error.log");
        bool isTray = args != null && args.Length > 0 && (
            string.Equals(args[0], "-Tray", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(args[0], "--tray", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(args[0], "/tray", StringComparison.OrdinalIgnoreCase));
        string modeFlag = isTray ? "-Tray" : "-Ui";

        try
        {
            ProcessStartInfo psi = new ProcessStartInfo
            {
                FileName = ResolvePowerShell(),
                Arguments = "-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File " + Quote(scriptPath) + " " + modeFlag,
                WorkingDirectory = baseDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardError = true
            };

            using (Process proc = Process.Start(psi))
            {
                if (proc == null)
                {
                    File.WriteAllText(logPath, "Failed to start PowerShell process." + Environment.NewLine, Encoding.UTF8);
                    return 1;
                }
                string stderr = proc.StandardError.ReadToEnd();
                proc.WaitForExit();
                if (proc.ExitCode != 0 && !string.IsNullOrWhiteSpace(stderr))
                {
                    File.WriteAllText(logPath, "ExitCode: " + proc.ExitCode + Environment.NewLine + stderr, Encoding.UTF8);
                }
                return proc.ExitCode;
            }
        }
        catch (Exception ex)
        {
            try { File.WriteAllText(logPath, ex.ToString(), Encoding.UTF8); } catch { }
            return 1;
        }
    }
}
