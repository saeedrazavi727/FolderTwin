' FolderTwin - create Desktop and Start Menu shortcuts (with the app icon).
Option Explicit

Dim fso, shell, appDir, psExe
Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")

appDir = fso.GetParentFolderName(WScript.ScriptFullName)
psExe = shell.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"

If Not fso.FileExists(appDir & "\ui.ps1") Then
    MsgBox "ui.ps1 was not found next to this file.", 16, "FolderTwin"
    WScript.Quit 1
End If

Dim targets, t, lnkPath, sc
targets = Array(shell.SpecialFolders("Desktop"), shell.SpecialFolders("Programs"))

For Each t In targets
    lnkPath = t & "\FolderTwin.lnk"
    Set sc = shell.CreateShortcut(lnkPath)
    sc.TargetPath = psExe
    sc.Arguments = "-NoProfile -STA -WindowStyle Hidden -File """ & appDir & "\ui.ps1"""
    sc.WorkingDirectory = appDir
    sc.IconLocation = appDir & "\app.ico,0"
    sc.WindowStyle = 1
    sc.Description = "FolderTwin"
    sc.Save
    If Err.Number <> 0 Then
        MsgBox "Could not create shortcut: " & lnkPath & vbCrLf & Err.Description, 48, "FolderTwin"
        Err.Clear
    End If
Next

MsgBox "Shortcuts created on the Desktop and in the Start Menu.", 64, "FolderTwin"
