# vicidial-pbx — VICIDIAL one-code installer (+ PBX diagnostics archive)

A single-file installer that pulls a full **VICIDIAL contact center** onto a
fresh **Ubuntu / Debian** machine with one command, plus the diagnostic
harness and reports from the ViciBox PBX investigation kept in
[`diagnostics/`](diagnostics/).

## One-code install

On a fresh Ubuntu 20.04+ / Debian 11+ machine, as root:

```bash
curl -fsSL https://raw.githubusercontent.com/anupamnath/vicidial-pbx/main/install.sh | bash
```

That's it. The script:

1. installs apache2, PHP, MariaDB, perl, build tools (`apt`)
2. installs the CPAN modules VICIDIAL needs (`cpanm`)
3. builds **Asterisk 18.21.0-vici** from the official
   `download.vicidial.com` tarball (or use `--no-asterisk-build` for the
   distro package, `--skip-asterisk` if Asterisk is already there)
4. installs English prompt sounds
5. clones the full VICIDIAL/astguiclient source into `/usr/src/astguiclient`
6. creates the `asterisk` database + `cron`/`custom` users and seeds the schema
7. writes `/etc/astguiclient.conf`
8. runs the official `perl install.pl` (the only interactive part — follow it)
9. installs the crontab and `/etc/rc.local`, prints a summary

Generated DB passwords and your options are saved to
`/root/.vicidial-install.env` (chmod 600) so re-runs stay stable.

### Useful options

```bash
# use the official VICIDIAL SVN instead of the GitHub mirror
curl -fsSL .../install.sh | bash -s -- --src svn

# build a different -vici asterisk
... | bash -s -- --asterisk-ver 16.30.1

# distro asterisk package instead of building
... | bash -s -- --no-asterisk-build

# fixed server IP / known DB passwords / non-interactive
... | bash -s -- --server-ip 10.0.0.5 --cron-db-pass X --custom-db-pass Y --yes
```

Full list: `bash install.sh --help`.

## Update an existing install

```bash
curl -fsSL https://raw.githubusercontent.com/anupamnath/vicidial-pbx/main/install.sh | bash -s -- --update
```

This pulls the source (git pull / svn up), re-runs `install.pl`
(choose **Upgrade** when offered), refreshes cron, and restarts
apache/mariadb. Asterisk is deliberately *not* restarted automatically —
do `systemctl restart asterisk` in a quiet window (it drops calls).

## Update the installer itself

```bash
git clone https://github.com/anupamnath/vicidial-pbx.git
cd vicidial-pbx
bash install.sh --update-self     # git pull --ff-only
```

## Source of VICIDIAL code

| Mode | URL | Notes |
|------|-----|-------|
| `--src git` (default) | `https://github.com/AZY0720/astguiclient.git` | full trunk/ checkout (install.pl, www, agi, extras SQL) |
| `--src svn` | `svn://svn.eflo.net/agc_2-X/trunk` | official VICIDIAL SVN |
| `--src local --src-dir PATH` | any local checkout | e.g. `/usr/src/astguiclient/trunk` copied off a ViciBox |

## Repo layout

```
install.sh     one-code installer/updater (this file's companion)
crontab        full VICIDIAL crontab template pulled by install.sh
README.md      this file
diagnostics/   ViciBox PBX investigation archive: REPORT.md (480 root-cause,
               CloakShield/VOS3000 route, ViciPhone custom outbound CLI
               feature), sshx.py harness, diag captures through 180, run.vbs
               remote exec, served-asset captures (vp_served*), and the
               2026-12-14 outbound-CLI fix: vici_phone_20261214c.js +
               vp_template_20261214c.php (byte-identical to the server,
               md5 79b50502b989e702ed50ad0dc679fdd8 / 30508341c346f07ae71391c058ae6a9b)
               and the patch record vici_phone_cli_fix.diff
```

## Notes & caveats

- `install.pl` is interactive by design (it's VICIDIAL's official
  installer). The script pre-seeds the database and writes
  `astguiclient.conf` so most prompts can just take defaults.
- Default web admin login after schema seed: **6001 / 1248** — change it.
- The GitHub mirror `AZY0720/astguiclient` was last pushed 2024-10; for
  bleeding-edge use `--src svn`.
- Tested targets: Debian 11/12, Ubuntu 20.04/22.04/24.04 (script warns but
  continues on other Debian-ish distros).