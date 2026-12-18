' Paper Desk service: runs node without a window and restarts it if it stops.
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
sh.CurrentDirectory = dir
Do
  sh.Run "cmd /c node src\main.js >> """ & sh.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PaperDesk\logs\daemon.out"" 2>&1", 0, True
  WScript.Sleep 3000
Loop
