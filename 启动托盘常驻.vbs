Dim fso, sh, dir, pwsh, pf, pf86, lad, scriptPath, pathEnv, pathDirs, d, candidate
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
scriptPath = fso.BuildPath(dir, "api_provider_switcher.ps1")
lad = sh.ExpandEnvironmentStrings("%LOCALAPPDATA%")
pf = sh.ExpandEnvironmentStrings("%ProgramFiles%")
pf86 = sh.ExpandEnvironmentStrings("%ProgramFiles(x86)%")
pwsh = lad & "\Programs\PowerShell\7\pwsh.exe"
If Not fso.FileExists(pwsh) Then pwsh = pf & "\PowerShell\7\pwsh.exe"
If Not fso.FileExists(pwsh) And pf86 <> "" And pf86 <> "%ProgramFiles(x86)%" Then pwsh = pf86 & "\PowerShell\7\pwsh.exe"
If Not fso.FileExists(pwsh) Then
    pwsh = ""
    pathEnv = sh.ExpandEnvironmentStrings("%PATH%")
    pathDirs = Split(pathEnv, ";")
    For Each d In pathDirs
        d = Trim(Replace(d, """", ""))
        If d <> "" Then
            candidate = fso.BuildPath(d, "pwsh.exe")
            If fso.FileExists(candidate) Then
                pwsh = candidate
                Exit For
            End If
        End If
    Next
    If pwsh = "" Then pwsh = "powershell.exe"
End If
sh.Run """" & pwsh & """ -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File """ & scriptPath & """ -Tray", 0, False
