Set sh = CreateObject("WScript.Shell")
sh.CurrentDirectory = "C:\Users\User\.cline\data\workspaces\chat\vicidial-check\diagnostics"
sh.Run "cmd /c python sshx.py @cmd71.txt > diag71.txt 2>&1", 0, False