Dim fso, sh, dir, pwsh, pf, lad, scriptPath
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
scriptPath = fso.BuildPath(dir, "api_provider_switcher.ps1")
lad = sh.ExpandEnvironmentStrings("%LOCALAPPDATA%")
pf = sh.ExpandEnvironmentStrings("%ProgramFiles%")
pwsh = lad & "\Programs\PowerShell\7\pwsh.exe"
If Not fso.FileExists(pwsh) Then pwsh = pf & "\PowerShell\7\pwsh.exe"
If Not fso.FileExists(pwsh) Then pwsh = "powershell.exe"
sh.Run """" & pwsh & """ -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File """ & scriptPath & """ -Tray", 0, False
