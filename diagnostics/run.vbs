Set sh = CreateObject("WScript.Shell")
sh.CurrentDirectory = "C:\Users\User\.cline\data\workspaces\chat\vicidial-check\diagnostics"
sh.Run "cmd /c python sshx.py @cmd.txt > diag64.txt 2>&1", 0, False