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
        string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        if (!string.IsNullOrEmpty(localAppData))
        {
            string p1 = Path.Combine(localAppData, @"Programs\PowerShell\7\pwsh.exe");
            if (File.Exists(p1)) return p1;
        }
        string progFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        if (!string.IsNullOrEmpty(progFiles))
        {
            string p2 = Path.Combine(progFiles, @"PowerShell\7\pwsh.exe");
            if (File.Exists(p2)) return p2;
        }
        return "powershell.exe";
    }

    [STAThread]
    private static int Main(string[] args)
    {
        string baseDir = AppDomain.CurrentDomain.BaseDirectory;
        string scriptPath = Path.Combine(baseDir, "api_provider_switcher.ps1");
        string logPath = Path.Combine(baseDir, "last_error.log");
        string modeFlag = (args != null && args.Length > 0 && string.Equals(args[0], "-Tray", StringComparison.OrdinalIgnoreCase))
            ? "-Tray"
            : "-Ui";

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
