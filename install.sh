#!/usr/bin/env bash
#===============================================================================
# VICIDIAL ONE-CODE INSTALLER for Ubuntu / Debian     #--VICIDIAL-ONECODE-INSTALLER--
#-------------------------------------------------------------------------------
# Fresh install (one line, as root):
#   curl -fsSL https://raw.githubusercontent.com/anupamnath/vicidial-pbx/main/install.sh | bash
#
# Update an existing VICIDIAL install:
#   curl -fsSL https://raw.githubusercontent.com/anupamnath/vicidial-pbx/main/install.sh | bash -s -- --update
#
# Update this installer itself (when the repo is cloned locally):
#   bash install.sh --update-self
#
# What "install" mode does:
#   1.  OS/root checks (Debian 11+/12, Ubuntu 20.04+)
#   2.  apt packages: apache2, php, mariadb, perl, build tools, sox, lame, ...
#   3.  Perl CPAN modules used by VICIDIAL cron/AGI scripts
#   4.  Asterisk: builds the official asterisk-<ver>-vici tarball from
#       download.vicidial.com (default 18.21.0), or uses the distro package
#       (--no-asterisk-build), or skips entirely (--skip-asterisk)
#   5.  English prompt sounds (core + extra, gsm)
#   6.  VICIDIAL/astguiclient source into /usr/src/astguiclient:
#         git   https://github.com/AZY0720/astguiclient.git  (default; trunk/)
#         svn   svn://svn.eflo.net/agc_2-X/trunk             (--src svn)
#         local any dir containing install.pl                (--src local --src-dir /path)
#   7.  MariaDB: database `asterisk`, users cron/custom, schema seeding
#   8.  /etc/astguiclient.conf
#   9.  Runs the official installer: perl install.pl  (interactive - follow it)
#   10. Crontab + rc.local + final summary
#
# Everything is idempotent: re-running refreshes/updates instead of breaking.
# Generated passwords and choices are persisted to /root/.vicidial-install.env
#===============================================================================
set -u

#--- Re-exec guard: when this script is piped (curl ... | bash), bash itself
#--- consumes stdin, so the interactive install.pl would get EOF instead of a
#--- keyboard. Detect that case ($0 is just "bash"), re-download a copy and
#--- re-exec it with stdin wired to /dev/tty. ------------------------------------
if [ -z "${VICIDIAL_REEXEC:-}" ] && [ ! -t 0 ]; then
    case "${0##*/}" in
        bash|sh|dash|ksh)
            _REPO_RAW="https://raw.githubusercontent.com/anupamnath/vicidial-pbx/main"
            _COPY="$(mktemp /tmp/vici-install.XXXXXX.sh)"
            _OK=0
            curl -fsSL "$_REPO_RAW/install.sh" -o "$_COPY" 2>/dev/null && [ -s "$_COPY" ] && _OK=1
            if [ "$_OK" != 1 ] && command -v wget >/dev/null 2>&1; then
                wget -q -O "$_COPY" "$_REPO_RAW/install.sh" 2>/dev/null && [ -s "$_COPY" ] && _OK=1
            fi
            if [ "$_OK" = 1 ]; then
                if [ -e /dev/tty ]; then
                    VICIDIAL_REEXEC=1 exec bash "$_COPY" "$@" < /dev/tty
                else
                    VICIDIAL_REEXEC=1 exec bash "$_COPY" "$@"
                fi
            fi
            rm -f "$_COPY"
            printf '\033[1;33m[warn]\033[0m could not re-download installer copy - running in place;' \
                   " install.pl may need a TTY (try: bash <(curl -fsSL $_REPO_RAW/install.sh))\n" >&2
            ;;
    esac
fi

#--- Defaults (every one can be overridden by env var or CLI flag) -------------
REPO_RAW="https://raw.githubusercontent.com/anupamnath/vicidial-pbx/main"
GIT_URL="https://github.com/AZY0720/astguiclient.git"   # full astguiclient+VICIDIAL source (trunk/)
SVN_URL="svn://svn.eflo.net/agc_2-X/trunk"              # official VICIDIAL SVN
DL_BASE="http://download.vicidial.com/required-apps"    # official -vici asterisk tarballs
ASTERISK_VER="18.21.0"
SRC_ROOT="/usr/src/astguiclient"
SRC_MODE="git"          # git | svn | local
SRC_DIR=""
ENV_FILE="/root/.vicidial-install.env"
MODE="install"          # install | update | update-self
ASSUME_YES=0
AST_MODE="build"        # build | distro | skip
FORCE_CONF=0

SCRIPT_PATH="${BASH_SOURCE[0]:-}"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" 2>/dev/null && pwd || true)"

#--- Helpers -------------------------------------------------------------------
log()  { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[fatal]\033[0m %s\n' "$*" >&2; exit 1; }
pause() { [ "$ASSUME_YES" = 1 ] && return 0; printf '    Press Enter to continue...'; read -r _ || true; }
usage() {
    cat <<USAGE
VICIDIAL one-code installer / updater for Ubuntu & Debian

Usage:
  curl -fsSL $REPO_RAW/install.sh | bash            [options]   fresh install
  curl -fsSL $REPO_RAW/install.sh | bash -s -- --update         update VICIDIAL
  bash install.sh --update-self                                update this script

Options:
  --install              full install (default)
  --update               update existing install: pull source, re-run
                         install.pl (choose Upgrade), restart services
  --update-self          git pull this repo if cloned locally, else show curl cmd
  --src git|svn|local    source mode (default: git)
  --src-dir PATH         with --src local: dir containing install.pl
                         (or its parent, e.g. a trunk/ checkout)
  --git-url URL          override the git mirror URL
  --asterisk-ver VER     -vici tarball version (default: $ASTERISK_VER)
  --no-asterisk-build    use the distro asterisk package instead of building
  --skip-asterisk        do not install/upgrade asterisk at all
  --server-ip IP         override auto-detected server IP
  --cron-db-pass PASS    MySQL user 'cron' password (default: random, saved
                         to $ENV_FILE)
  --custom-db-pass PASS  MySQL user 'custom' password (default: random)
  --force-conf           overwrite an existing /etc/astguiclient.conf
  --yes                  non-interactive best effort (skip pauses)
  -h, --help             this help

Environment variables equivalent to flags: VICIDIAL_SERVER_IP, VICIDIAL_SRC,
VICIDIAL_SRC_DIR, VICIDIAL_GIT_URL, VICIDIAL_ASTERISK_VER, VICIDIAL_CRON_DB_PASS,
VICIDIAL_CUSTOM_DB_PASS.
USAGE
}

#--- Restore previous run's settings (so CLI flags below can override them) -----
if [ -f "$ENV_FILE" ]; then
    # shellcheck disable=SC1090
    . "$ENV_FILE"
    info "loaded previous settings from $ENV_FILE"
fi

#--- Arg parsing ----------------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        --install)          MODE="install" ;;
        --update|-u)        MODE="update" ;;
        --update-self|-U)   MODE="update-self" ;;
        --src)              SRC_MODE="${2:?--src needs git|svn|local}"; VICIDIAL_SRC="$SRC_MODE"; shift ;;
        --src-dir)          SRC_MODE="local"; SRC_DIR="${2:?}"; VICIDIAL_SRC="local"; VICIDIAL_SRC_DIR="$SRC_DIR"; shift ;;
        --git-url)          GIT_URL="${2:?}"; VICIDIAL_GIT_URL="$GIT_URL"; shift ;;
        --asterisk-ver)     ASTERISK_VER="${2:?}"; VICIDIAL_ASTERISK_VER="$ASTERISK_VER"; shift ;;
        --no-asterisk-build) AST_MODE="distro" ;;
        --skip-asterisk)    AST_MODE="skip" ;;
        --server-ip)        VICIDIAL_SERVER_IP="${2:?}"; shift ;;
        --cron-db-pass)     VICIDIAL_CRON_DB_PASS="${2:?}"; shift ;;
        --custom-db-pass)   VICIDIAL_CUSTOM_DB_PASS="${2:?}"; shift ;;
        --force-conf)       FORCE_CONF=1 ;;
        --yes|-y)           ASSUME_YES=1 ;;
        -h|--help)          usage; exit 0 ;;
        *)                  die "unknown option: $1  (see --help)" ;;
    esac
    shift
done

[ -n "${VICIDIAL_SRC:-}" ]          && SRC_MODE="$VICIDIAL_SRC"
[ -n "${VICIDIAL_SRC_DIR:-}" ]      && { SRC_MODE="local"; SRC_DIR="$VICIDIAL_SRC_DIR"; }
[ -n "${VICIDIAL_GIT_URL:-}" ]      && GIT_URL="$VICIDIAL_GIT_URL"
[ -n "${VICIDIAL_ASTERISK_VER:-}" ] && ASTERISK_VER="$VICIDIAL_ASTERISK_VER"

#--- Mode: update-self -----------------------------------------------------------
if [ "$MODE" = "update-self" ]; then
    if [ -n "$SCRIPT_DIR" ] && git -C "$SCRIPT_DIR" rev-parse --git-dir >/dev/null 2>&1; then
        log "Updating $SCRIPT_DIR from origin"
        git -C "$SCRIPT_DIR" pull --ff-only || die "git pull failed (local changes?)"
        log "Installer updated. Re-run: bash $SCRIPT_DIR/install.sh --update"
    else
        log "Not running from a git clone - re-pull the script with:"
        echo
        echo "  curl -fsSL $REPO_RAW/install.sh -o install.sh && bash install.sh --update"
        echo
    fi
    exit 0
fi
#--- Preflight ------------------------------------------------------------------
[ "$(id -u)" = 0 ] || die "must run as root (sudo bash install.sh)"

if [ -r /etc/os-release ]; then
    . /etc/os-release
    case "${ID:-} ${ID_LIKE:-}" in
        *debian*|*ubuntu*) ;;
        *) warn "unusual OS (${PRETTY_NAME:-unknown}) - continuing anyway" ;;
    esac
else
    warn "no /etc/os-release - cannot verify Debian/Ubuntu; continuing"
fi

export DEBIAN_FRONTEND=noninteractive
command -v apt-get >/dev/null 2>&1 || die "apt-get not found - this installer targets Debian/Ubuntu"

#--- Generate/persist passwords (settings file was already sourced pre-args) ----
gen_pass() { openssl rand -hex 12 2>/dev/null || head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
: "${VICIDIAL_CRON_DB_PASS:=$(gen_pass)}"
: "${VICIDIAL_CUSTOM_DB_PASS:=$(gen_pass)}"

#--- Server IP -------------------------------------------------------------------
if [ -z "${VICIDIAL_SERVER_IP:-}" ]; then
    VICIDIAL_SERVER_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')"
fi
[ -n "${VICIDIAL_SERVER_IP:-}" ] || VICIDIAL_SERVER_IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
[ -n "${VICIDIAL_SERVER_IP:-}" ] || die "could not detect server IP - pass --server-ip"
info "server IP: $VICIDIAL_SERVER_IP"

#--- Write settings file (source of truth for re-runs/updates) ---------------------
cat > "$ENV_FILE" <<EOF
# created by install.sh $(date -u +%FT%TZ) - source of truth for re-runs/updates
VICIDIAL_SERVER_IP='$VICIDIAL_SERVER_IP'
VICIDIAL_CRON_DB_PASS='$VICIDIAL_CRON_DB_PASS'
VICIDIAL_CUSTOM_DB_PASS='$VICIDIAL_CUSTOM_DB_PASS'
VICIDIAL_SRC='$SRC_MODE'
VICIDIAL_SRC_DIR='${SRC_DIR:-}'
VICIDIAL_GIT_URL='$GIT_URL'
VICIDIAL_ASTERISK_VER='$ASTERISK_VER'
EOF
chmod 600 "$ENV_FILE"
info "settings saved to $ENV_FILE (chmod 600)"

#--- Step functions ----------------------------------------------------------------
step_apt_base() {
    log "[1/8] apt base packages"
    apt-get update -y || die "apt-get update failed"
    apt-get install -y --no-install-recommends \
        apache2 libapache2-mod-perl2 php php-mysql php-cli \
        mariadb-server mariadb-client \
        perl libdbi-perl libdbd-mysql-perl libnet-telnet-perl \
        libterm-readkey-perl libjson-perl libwww-perl libemail-sender-perl \
        cpanminus git subversion curl wget sox lame screen \
        build-essential libssl-dev libncurses-dev uuid-dev \
        libxml2-dev libmpg123-dev libsrtp2-dev libjansson-dev sqlite3 \
        autoconf bison gettext \
        || die "apt package installation failed"
    a2enmod rewrite cgi alias >/dev/null 2>&1 || true
    systemctl enable --now apache2 mariadb >/dev/null 2>&1 || true
}

step_perl_modules() {
    log "[2/8] Perl CPAN modules (via cpanm; apt fallbacks already installed)"
    local mods="DBI DBD::mysql Net::Telnet Time::HiRes Switch JSON \
        Mail::Sendmail Term::ReadKey Text::CSV \
        Spreadsheet::ParseExcel Spreadsheet::WriteExcel \
        Proc::ProcessTable Net::Server LWP::UserAgent \
        IO::Scalar Crypt::Eksblowfish::Bcrypt MIME::Base64 \
        Bundle::CPAN CPAN"
    local failed=""
    for m in $mods; do
        cpanm -f --notest "$m" >/dev/null 2>&1 || failed="$failed $m"
    done
    [ -n "$failed" ] && warn "cpanm could not build:$failed (install.pl re-checks these; many are optional)"
    # perl-agi is shipped inside the source tree (libs/) - nothing extra needed
}
step_asterisk() {
    log "[3/8] Asterisk (mode: $AST_MODE, version target: $ASTERISK_VER)"
    case "$AST_MODE" in
        skip)
            info "skipped per --skip-asterisk" ;;
        distro)
            if command -v asterisk >/dev/null 2>&1; then
                info "asterisk already present: $(asterisk -rx 'core show version' 2>/dev/null | head -1)"
            else
                apt-get install -y asterisk || die "apt asterisk install failed"
            fi
            ASTERISK_VER="$(asterisk -rx 'core show version' 2>/dev/null | awk '{print $2}' | cut -d'~' -f1)"
            [ -n "$ASTERISK_VER" ] || ASTERISK_VER="18"
            info "using distro asterisk $ASTERISK_VER" ;;
        build)
            if command -v asterisk >/dev/null 2>&1 && [ "${VICIDIAL_FORCE_AST_BUILD:-0}" != 1 ]; then
                info "asterisk already present: $(asterisk -rx 'core show version' 2>/dev/null | head -1)"
                info "(set VICIDIAL_FORCE_AST_BUILD=1 to rebuild anyway)"
            else
                mkdir -p /usr/src/asterisk-build && cd /usr/src/asterisk-build
                local tgz="asterisk-${ASTERISK_VER}-vici.tar.gz"
                [ -f "$tgz" ] || wget -q "$DL_BASE/$tgz" || die "download failed: $DL_BASE/$tgz"
                tar -xzf "$tgz"
                cd "asterisk-${ASTERISK_VER}"
                ./configure --libdir=/usr/lib --with-gsm=internal --with-ssl \
                    --with-pjproject-bundled --with-jansson-bundled \
                    > /tmp/asterisk-configure.log 2>&1 \
                    || { tail -20 /tmp/asterisk-configure.log; die "asterisk configure failed"; }
                # enable the modules VICIDIAL expects (best-effort; guard each)
                make menuselect/menuselect menuselect-tree menuselect.makeopts >/dev/null 2>&1 || true
                if [ -x menuselect/menuselect ]; then
                    for mm in app_confbridge res_http_websocket format_mp3 res_srtp \
                              cdr_csv cdr_sqlite3_custom res_config_sqlite3; do
                        menuselect/menuselect --enable "$mm" menuselect.makeopts >/dev/null 2>&1 || true
                    done
                fi
                make -j"$(nproc)" all > /tmp/asterisk-make.log 2>&1 \
                    || { tail -20 /tmp/asterisk-make.log; die "asterisk make failed"; }
                make install > /tmp/asterisk-makeinst.log 2>&1 || die "make install failed"
                [ -d /etc/asterisk ] || make samples > /dev/null 2>&1 || true
                ldconfig
                # source builds ship no systemd unit - create a minimal one
                if [ ! -f /lib/systemd/system/asterisk.service ] && \
                   [ ! -f /etc/systemd/system/asterisk.service ] && \
                   [ ! -f /usr/lib/systemd/system/asterisk.service ] && \
                   command -v systemctl >/dev/null 2>&1; then
                    cat > /etc/systemd/system/asterisk.service <<UNIT
[Unit]
Description=Asterisk VF (source build by install.sh)
After=network.target mariadb.service

[Service]
Type=forking
ExecStart=/usr/sbin/safe_asterisk
ExecStop=/usr/sbin/asterisk -rx "core stop now"
Restart=on-failure

[Install]
WantedBy=multi-user.target
UNIT
                    systemctl daemon-reload
                    info "created /etc/systemd/system/asterisk.service"
                fi
                systemctl enable --now asterisk >/dev/null 2>&1 || /usr/sbin/asterisk -f -U root -G root -D &
                info "built and installed asterisk $ASTERISK_VER (-vici)"
            fi ;;
        *) die "bad AST_MODE: $AST_MODE" ;;
    esac
}

step_sounds() {
    log "[4/8] Asterisk prompt sounds (en, gsm)"
    mkdir -p /var/lib/asterisk/sounds && cd /var/lib/asterisk/sounds
    local t
    for t in asterisk-core-sounds-en-gsm-current asterisk-extra-sounds-en-gsm-current; do
        if [ -f "/tmp/$t.tar.gz" ] || wget -q -P /tmp "$DL_BASE/$t.tar.gz"; then
            tar -xzf "/tmp/$t.tar.gz" -C /var/lib/asterisk/sounds 2>/dev/null || true
            info "installed $t"
        else
            warn "sound pack $t not downloadable - continuing"
        fi
    done
}

step_source() {
    log "[5/8] VICIDIAL / astguiclient source (mode: $SRC_MODE)"
    mkdir -p "$(dirname "$SRC_ROOT")"
    case "$SRC_MODE" in
        git)
            if [ -d "$SRC_ROOT/.git" ]; then
                info "existing clone - pulling"
                git -C "$SRC_ROOT" pull --ff-only || warn "git pull failed - using current checkout"
            elif [ -f "$SRC_ROOT/install.pl" ] || [ -f "$SRC_ROOT/trunk/install.pl" ]; then
                info "non-git checkout present at $SRC_ROOT - leaving as-is"
            else
                rm -rf "$SRC_ROOT"
                git clone "$GIT_URL" "$SRC_ROOT" || die "git clone $GIT_URL failed"
            fi ;;
        svn)
            if [ -d "$SRC_ROOT/.svn" ] || [ -d "$SRC_ROOT/trunk/.svn" ]; then
                info "existing svn checkout - updating"
                svn up "$SRC_ROOT" || warn "svn up failed"
            else
                rm -rf "$SRC_ROOT"
                svn checkout "$SVN_URL" "$SRC_ROOT" || die "svn checkout failed"
            fi ;;
        local)
            [ -n "$SRC_DIR" ] && [ -d "$SRC_DIR" ] || die "--src-dir must point at an existing directory"
            if [ -f "$SRC_DIR/install.pl" ]; then
                TRUNK_SRC="$SRC_DIR"
            elif [ -f "$SRC_DIR/trunk/install.pl" ]; then
                TRUNK_SRC="$SRC_DIR/trunk"
            else
                die "no install.pl found in $SRC_DIR (or $SRC_DIR/trunk)"
            fi
            _src_real="$(cd "$TRUNK_SRC" && pwd -P)"
            _dst_parent="$(cd "$(dirname "$SRC_ROOT")" 2>/dev/null && pwd -P || echo "$(dirname "$SRC_ROOT")")"
            _dst_real="$_dst_parent/$(basename "$SRC_ROOT")"
            case "$_src_real/" in
                "$_dst_real"/*)
                    info "source lives inside $SRC_ROOT - keeping in place" ;;
                "$_src_real")
                    info "source dir IS $SRC_ROOT - nothing to copy" ;;
                *)
                    rm -rf "$SRC_ROOT"
                    cp -a "$TRUNK_SRC" "$SRC_ROOT" || die "copy of $TRUNK_SRC failed"
                    info "copied $TRUNK_SRC -> $SRC_ROOT" ;;
            esac ;;
        *) die "bad SRC_MODE: $SRC_MODE (git|svn|local)" ;;
    esac
    # normalize: TRUNK_DIR is the directory containing install.pl
    if [ -f "$SRC_ROOT/install.pl" ]; then TRUNK_DIR="$SRC_ROOT"
    elif [ -f "$SRC_ROOT/trunk/install.pl" ]; then TRUNK_DIR="$SRC_ROOT/trunk"
    else die "install.pl not found under $SRC_ROOT after fetch"; fi
    info "trunk dir: $TRUNK_DIR"
}
step_database() {
    log "[6/8] MariaDB: database, users, schema"
    systemctl start mariadb >/dev/null 2>&1 || true
    local i=0
    until mysqladmin ping >/dev/null 2>&1; do
        i=$((i+1)); [ "$i" -gt 30 ] && die "mariadb did not come up"
        sleep 2
    done
    mysql -uroot <<SQL
CREATE DATABASE IF NOT EXISTS asterisk DEFAULT CHARACTER SET utf8 COLLATE utf8_unicode_ci;
CREATE USER IF NOT EXISTS 'cron'@'localhost' IDENTIFIED BY '$VICIDIAL_CRON_DB_PASS';
CREATE USER IF NOT EXISTS 'custom'@'localhost' IDENTIFIED BY '$VICIDIAL_CUSTOM_DB_PASS';
ALTER USER 'cron'@'localhost' IDENTIFIED BY '$VICIDIAL_CRON_DB_PASS';
ALTER USER 'custom'@'localhost' IDENTIFIED BY '$VICIDIAL_CUSTOM_DB_PASS';
GRANT SELECT,INSERT,UPDATE,DELETE,LOCK TABLES ON asterisk.* TO 'cron'@'localhost';
GRANT SELECT,INSERT,UPDATE,DELETE,LOCK TABLES ON asterisk.* TO 'custom'@'localhost';
GRANT RELOAD,PROCESS,SHOW VIEW,EVENT,TRIGGER ON *.* TO 'cron'@'localhost';
FLUSH PRIVILEGES;
SQL
    # seed schema on first run only (idempotent guard: vicidial_users table)
    if ! mysql -uroot asterisk -e "SHOW TABLES LIKE 'vicidial_users';" 2>/dev/null | grep -q vicidial_users; then
        info "first run - seeding schema from $TRUNK_DIR/extras/"
        mysql -uroot asterisk < "$TRUNK_DIR/extras/MySQL_AST_CREATE_tables.sql" \
            || die "MySQL_AST_CREATE_tables.sql failed"
        mysql -uroot asterisk < "$TRUNK_DIR/extras/first_server_install.sql" \
            || die "first_server_install.sql failed"
        mysql -uroot asterisk -e "update servers set asterisk_version='$ASTERISK_VER';" || true
    else
        info "schema already present - skipping seed"
    fi
}

step_conf() {
    log "[7/8] /etc/astguiclient.conf"
    if [ -f /etc/astguiclient.conf ] && [ "$FORCE_CONF" != 1 ]; then
        info "exists - leaving in place (use --force-conf to overwrite)"
    else
        cat > /etc/astguiclient.conf <<EOF
# astguiclient.conf - generated by install.sh $(date -u +%FT%TZ)
PATHhome => /usr/share/astguiclient
PATHlogs => /var/log/astguiclient
PATHagi => /var/lib/asterisk/agi-bin
PATHweb => /var/www/html
PATHsounds => /var/lib/asterisk/sounds
PATHmonitor => /var/spool/asterisk/monitor
PATHDONEmonitor => /var/spool/asterisk/monitorDONE

VARserver_ip => $VICIDIAL_SERVER_IP

VARDB_server => localhost
VARDB_database => asterisk
VARDB_user => cron
VARDB_pass => $VICIDIAL_CRON_DB_PASS
VARDB_custom_user => custom
VARDB_custom_pass => $VICIDIAL_CUSTOM_DB_PASS
VARDB_port => 3306

VARactive_keepalives => 1234568
VARasterisk_version => ${ASTERISK_VER%%.*}.X

VARFTP_host => $VICIDIAL_SERVER_IP
VARFTP_user => cron
VARFTP_pass => $VICIDIAL_CRON_DB_PASS
VARFTP_port => 21
VARFTP_dir => RECORDINGS
VARHTTP_path => http://$VICIDIAL_SERVER_IP

VARREPORT_host => $VICIDIAL_SERVER_IP
VARREPORT_user => cron
VARREPORT_pass => $VICIDIAL_CRON_DB_PASS
VARREPORT_port => 21
VARREPORT_dir => REPORTS
EOF
        chmod 600 /etc/astguiclient.conf
        info "written"
    fi
}
step_install_pl() {
    log "[8/8] Official installer: perl install.pl"
    info "Follow the prompts in $TRUNK_DIR (defaults are fine; say Y to"
    info "'Copy sample configuration files to /etc/asterisk/'). On an existing"
    info "install, choose the Upgrade path when offered."
    pause
    ( cd "$TRUNK_DIR" && perl install.pl ) || warn "install.pl exited non-zero - review its output above"
}

step_cron_rclocal() {
    log "Crontab + rc.local"
    if ! crontab -l 2>/dev/null | grep -q 'AST_CRON_audio_1_move_mix'; then
        if ! curl -fsSL "$REPO_RAW/crontab" -o /root/vicidial-crontab 2>/dev/null; then
            warn "could not download crontab template - embedding minimal one"
            cat > /root/vicidial-crontab <<'CRONEOF'
### VICIDIAL crontab (minimal, embedded by install.sh)
0,3,6,9,12,15,18,21,24,27,30,33,36,39,42,45,48,51,54,57 * * * * /usr/share/astguiclient/AST_CRON_audio_1_move_mix.pl --MIX
0,3,6,9,12,15,18,21,24,27,30,33,36,39,42,45,48,51,54,57 * * * * /usr/share/astguiclient/AST_CRON_audio_1_move_VDonly.pl
1,4,7,10,13,16,19,22,25,28,31,34,37,40,43,46,49,52,55,58 * * * * /usr/share/astguiclient/AST_CRON_audio_2_compress.pl --MP3
* * * * * /usr/share/astguiclient/ADMIN_keepalive_ALL.pl --cu3way
* * * * * /usr/share/astguiclient/AST_manager_kill_hung_congested.pl
* * * * * /usr/share/astguiclient/AST_vm_update.pl
* * * * * /usr/share/astguiclient/AST_conf_update.pl
11 * * * * /usr/share/astguiclient/AST_flush_DBqueue.pl -q
33 * * * * /usr/share/astguiclient/AST_cleanup_agent_log.pl
50 0 * * * /usr/share/astguiclient/AST_cleanup_agent_log.pl --last-24hours
* * * * * /usr/share/astguiclient/AST_VDhopper.pl -q
1 1,7 * * * /usr/share/astguiclient/ADMIN_adjust_GMTnow_on_leads.pl --debug
2 1 * * * /usr/share/astguiclient/AST_reset_mysql_vars.pl
3 1 * * * /usr/share/astguiclient/AST_DB_optimize.pl
2 0 * * 0 /usr/share/astguiclient/AST_agent_week.pl
22 0 * * * /usr/share/astguiclient/AST_agent_day.pl
28 0 * * * /usr/bin/find /var/log/astguiclient -maxdepth 1 -type f -mtime +2 -print | xargs rm -f
29 0 * * * /usr/bin/find /var/log/asterisk -maxdepth 3 -type f -mtime +2 -print | xargs rm -f
25 0 * * * /usr/share/astguiclient/AST_DB_dead_cb_purge.pl --purge-non-cb -q
1 7 * * * /usr/share/astguiclient/AST_dialer_inventory_snapshot.pl -q --override-24hours
* * * * * /usr/share/astguiclient/AST_inbound_email_parser.pl
CRONEOF
        fi
        crontab /root/vicidial-crontab && info "crontab installed (copy kept at /root/vicidial-crontab)"
    else
        info "crontab already present"
    fi
    if [ ! -x /etc/rc.local ]; then
        cat > /etc/rc.local <<'RCEOF'
#!/bin/sh -e
# VICIDIAL boot helpers (installed by install.sh)
systemctl restart apache2 mariadb 2>/dev/null || true
exit 0
RCEOF
        chmod +x /etc/rc.local
        systemctl enable rc-local >/dev/null 2>&1 || true
        info "/etc/rc.local created"
    fi
}

step_summary() {
    log "DONE"
    cat <<SUM

  VICIDIAL web admin:   http://$VICIDIAL_SERVER_IP/vicidial/admin.php
  Agent login:          http://$VICIDIAL_SERVER_IP/vicidial/
  Default admin user:   6001 / 1248   <- CHANGE THIS
  Server IP in config:  $VICIDIAL_SERVER_IP
  Settings/credentials: $ENV_FILE
  Source checkout:      ${TRUNK_DIR:-$SRC_ROOT}
  Update VICIDIAL:      bash install.sh --update
                        (or: curl -fsSL $REPO_RAW/install.sh | bash -s -- --update)

  If install.pl left them to you:
    - /usr/share/astguiclient/ADMIN_area_code_populate.pl
    - create users/lists/campaigns in the web admin
    - point your SIP trunk(s) at this server

SUM
}
#--- Mode: update -----------------------------------------------------------------
if [ "$MODE" = "update" ]; then
    [ -d "$SRC_ROOT" ] || [ -d /usr/share/astguiclient ] \
        || die "no existing VICIDIAL install found ($SRC_ROOT missing) - run install first"
    log "UPDATE mode"
    # make sure settings are known
    step_source
    step_database
    step_conf
    step_install_pl
    step_cron_rclocal
    log "Restarting services"
    systemctl restart apache2 mariadb 2>/dev/null || true
    if command -v asterisk >/dev/null 2>&1; then
        asterisk -rx "core show uptime" >/dev/null 2>&1 || systemctl start asterisk 2>/dev/null || true
        warn "asterisk NOT restarted automatically - restart during a quiet window:"
        warn "  systemctl restart asterisk   (drops all active calls)"
    fi
    step_summary
    exit 0
fi

#--- Mode: install (default) ---------------------------------------------------------
log "VICIDIAL ONE-CODE INSTALLER  (mode=install, src=$SRC_MODE, asterisk=$AST_MODE/$ASTERISK_VER)"
[ "$ASSUME_YES" != 1 ] && { pause; }

step_apt_base
step_perl_modules
step_asterisk
step_sounds
step_source
step_database
step_conf
step_install_pl
step_cron_rclocal
step_summary
#<<APPEND>>