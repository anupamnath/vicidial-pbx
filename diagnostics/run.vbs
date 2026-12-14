Set sh = CreateObject("WScript.Shell")
sh.CurrentDirectory = "C:\Users\User\.cline\data\workspaces\chat\vicidial-check\diagnostics"
sh.Run "cmd /c python sshx.py @cmd72.txt > diag72.txt 2>&1", 0, False