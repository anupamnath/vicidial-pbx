#!/usr/bin/env python
"""Simple paramiko SSH helper: python sshx.py "<remote command>" [host] [user] [password]"""
import sys
import paramiko

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else "echo ok"
    if arg.startswith("@"):
        with open(arg[1:], "r", encoding="utf-8") as f:
            cmd = f.read()
    else:
        cmd = arg
    host = sys.argv[2] if len(sys.argv) > 2 else "78.17.72.209"
    user = sys.argv[3] if len(sys.argv) > 3 else "root"
    password = sys.argv[4] if len(sys.argv) > 4 else "m00n1234"

    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    client.connect(host, username=user, password=password, timeout=20,
                   allow_agent=False, look_for_keys=False)
    stdin, stdout, stderr = client.exec_command(cmd, timeout=120)
    out = stdout.read().decode("utf-8", errors="replace")
    err = stderr.read().decode("utf-8", errors="replace")
    rc = stdout.channel.recv_exit_status()
    print(out)
    if err.strip():
        print("--- STDERR ---")
        print(err)
    print(f"--- EXIT: {rc} ---")
    client.close()

if __name__ == "__main__":
    main()