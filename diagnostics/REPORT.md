# VICidial Setup Report — CloakShield (78.17.72.209)

Date: 2026-12-13 · Server: calling.cloakshield.info / 78.17.72.209 (openSUSE Leap 15.6, VICidial 3.x, Asterisk 18, **chan_pjsip only** — chan_sip NOT loaded)

## 1. What was added

### Outbound route: prefix 020 → gateway 69.197.176.87
Row in `vicidial_server_carriers` (DB `asterisk`):

| field | value |
|---|---|
| carrier_id | `CLOAK020` |
| carrier_name | CloakShield Route 020 |
| protocol | `PJSIP` |
| server_ip | 78.17.72.209 |
| active | Y |
| user_group | ---ALL--- |
| globals_string | `CLOAK020TRK=Cloak020` |
| account_entry | `[Cloak020]` aor (static `contact = sip:69.197.176.87`), identify (`match = 69.197.176.87`), endpoint (context=default, ulaw, rtp_symmetric, rewrite_contact, …) |
| dialplan_entry | `exten => _020X.,1,AGI(agi://127.0.0.1:4577/call_log)` / `n,Dial(PJSIP/${EXTEN}@Cloak020,60,To)` / `n,Hangup()` |

### Phone users (clients) for ViciPhone (WebRTC softphones)
`asterisk.phones` rows, protocol `PJSIP`, template `VICIphonePJSIP` (transport-wss, ICE, DTLS, rtcp_mux):

| ext | dialplan# | SIP login | SIP password (phones.pass = conf_secret) | voicemail |
|---|---|---|---|---|
| gs103 | 103 | gs103 | `Vici103!` | 103 |
| gs104 | 104 | gs104 | `Vici104!` | 104 |

### VICidial users
`vicidial_users` rows, user_level 1, group `Agent`, active Y:

| user | pass | full_name | phone_login / phone_pass |
|---|---|---|---|
| 1003 | agent1003 | Client Agent 03 | gs103 / Vici103! |
| 1004 | agent1004 | Client Agent 04 | gs104 / Vici104! |

Backup before changes: `/root/vici-backup-2026-12-13-1131.sql` (carriers, users, user_groups, phones).

## 2. Where the route IP is set

The **only** place the gateway IP lives is the `vicidial_server_carriers` table
(UI: `admin.php` → Servers → Server Carriers). Nothing in `/etc/asterisk/` holds it manually.

Generation chain (cron `* * * * * /usr/share/astguiclient/ADMIN_keepalive_ALL.pl`):
1. keepalive selects carriers `where server_ip IN('<server>','0.0.0.0') and active='Y'` per protocol.
2. Writes `BUILDextensions-vicidial.conf` (globals + dialplan_entry), `BUILDpjsip-vicidial.conf` (account_entry + template), `BUILDpjsip_wizard-vicidial.conf` (wizard phones).
3. Compares with live files; on difference: `cp` over, reload, reset `servers.rebuild_conf_files='N'`.
4. Rebuild only happens when `servers.rebuild_conf_files='Y'` — admin.php sets it on save; after manual SQL you must set it yourself:
   `UPDATE servers SET rebuild_conf_files='Y' WHERE server_ip='78.17.72.209';` (or run ADMIN_keepalive_ALL.pl once).

Resulting live files:
- `/etc/asterisk/pjsip-vicidial.conf` — included by `/etc/asterisk/pjsip.conf` (`#include`, line 45) → carrier objects.
- `/etc/asterisk/pjsip_wizard-vicidial.conf` — included by `/etc/asterisk/pjsip_wizard.conf` (line 165) → softphone endpoints (gs103/gs104 on transport-wss).
## 3. How a call is placed via viciphone.php

1. Browser opens `https://calling.cloakshield.info/agc/ViciPhone/src/viciphone.php?phone_login=<base64>&phone_pass=<base64>&options=<base64>`.
2. `viciphone.php` base64-decodes them → `$sip_uri = gs103@78.17.72.209`, `$auth_user=gs103`, `$password=Vici103!`; parses `WEBSOCKETURL<url>` from options → `$ws_server`.
3. `js/vici_phone.js` (JsSIP) builds a UA with that URI/password and `server: ws_server`, and **registers over SIP-over-WebSocket** to Asterisk's `transport-wss` (bound 0.0.0.0:5060; TLS via res_http_websocket / Asterisk HTTP TLS on 8089 with the calling.cloakshield.info cert). Auth = digest against the wizard endpoint's `inbound_auth` (username gs103, password = `phones.conf_secret` — note: NOT `phones.pass`).
4. Agent types digits and hits dial → `dialNumber()` → `mySession.invite(...)` sends a SIP INVITE for the typed number into Asterisk on endpoint gs103's context (`default`).
5. `[default]` includes `vicidial-auto` → `[vicidial-auto-external]`; a number starting `020` matches `_020X.` → AGI call_log → `Dial(PJSIP/020…@Cloak020,60,To)` → INVITE out to **69.197.176.87** with the full number (020… intact).
   ➜ So the agent dials `02012345678` and the gateway receives `02012345678`.
6. Inbound from the gateway: identify `match=69.197.176.87` maps the INVITE to endpoint Cloak020, context `default`.

## 4. Verification (live)

- `pjsip show endpoints` → `Cloak020` (Match: 69.197.176.87/32), `gs103`, `gs104` (transport-wss).
- `dialplan show 0201234567890@vicidial-auto-external` → 3 priorities, extensions-vicidial.conf:174-176.
- Generated: pjsip-vicidial.conf has [Cloak020] aor/identify/endpoint; wizard file has `inbound_auth/password=Vici103!` / `Vici104!`.
- `servers.rebuild_conf_files` back to `N` (keepalive completed cleanly).

## 5. Caveats / knobs

- **Prefix stripping:** route sends digits as dialed (with 020). If the carrier wants the prefix stripped, edit the carrier's `dialplan_entry` to `Dial(PJSIP/${EXTEN:3}@Cloak020,…)` and re-flag rebuild.
- **Gateway auth:** trunk assumed IP-authenticated (no SIP credentials). If 69.197.176.87 requires username/password, add `outbound_auth`/auth sections to the carrier `account_entry`.
- **Codecs:** phones got default `gsm+ulaw` (codecs_list empty) — **fixed 2nd pass:** `codecs_list='ulaw,alaw'` for gs103/gs104 (see §6 Fix 3).
- **SIP password gotcha:** the wizard uses `phones.conf_secret` as the registration password (default 'test'); keep it in sync with `phones.pass` and `vicidial_users.phone_pass`.
- **Legacy gs102** (protocol SIP) is orphaned — chan_sip isn't loaded, sip.conf/sip-vicidial.conf are dead config.
- **Rollback:**
  `DELETE FROM vicidial_server_carriers WHERE carrier_id='CLOAK020';`
  `DELETE FROM asterisk.phones WHERE extension IN ('gs103','gs104');`
  `DELETE FROM vicidial_users WHERE user IN ('1003','1004');`
  `UPDATE servers SET rebuild_conf_files='Y';` (or restore /root/vici-backup-2026-12-13-1131.sql)
- `/etc/asterisk/extensions-vicidial.conf` — the `_020X.` route.
- Dialplan chain: `[default]` → `include => vicidial-auto` → `[vicidial-auto-external]` → `_020X.` → `Dial(PJSIP/${EXTEN}@Cloak020,60,To)`.

## 6. Troubleshooting & fixes (2026-12-13, second pass)

Nothing had ever been called (`vicidial_log`/`vicidial_carrier_log` empty, no REGISTER ever
arrived), so the whole path was re-verified piece by piece and three defects were found and fixed.

### Fix 1 — carrier AoR contact (the real blocker for outbound)

Symptom (messages log, from `channel originate PJSIP/Cloak020/0201234567890 …`):

```
ERROR res_pjsip.c: Endpoint 'Cloak020': Could not create dialog to invalid URI '0201234567890'.
        Is endpoint registered and reachable?
ERROR chan_pjsip.c: Failed to create outgoing session to endpoint 'Cloak020'
```

Cause: the AoR was created from `contact = sip:69.197.176.87` — a SIP URI with **no user part
and no `@`** — and with `max_contacts` unset (`pjsip show aors` showed `MaxContact 0`).
chan_pjsip could not build a dialable Request-URI from it.

Fix — `vicidial_server_carriers.account_entry` for CLOAK020, AoR section now:

```
[Cloak020]
type = aor
max_contacts = 1
contact = sip:cloak020@69.197.176.87
qualify_frequency = 15
...
```

(`identify` and `endpoint` sections unchanged.) Then
`UPDATE servers SET rebuild_conf_files='Y' WHERE server_ip='78.17.72.209';` and let the
1-minute keepalive regenerate. After reload: `Aor: Cloak020  MaxContact 1`,
`Contact: Cloak020/sip:cloak020@69.197.176.87  Avail  RTT ~124 ms`.

### Fix 2 — `servers.external_web_socket_url`

`web_socket_url` was already correct (`wss://calling.cloakshield.info:8089/ws`), but
`external_web_socket_url` was empty; `vicidial.php`/`phone_only.php` use the external value
when `use_external_server_ip='Y'`, otherwise the generated agent webphone links can end up
without a `WEBSOCKETURL` option → JsSIP gets `ws_server=''` and never connects. Both columns
now set to `wss://calling.cloakshield.info:8089/ws`.

### Fix 3 — WebRTC codec list

`phones.codecs_list` was empty → wizard generated `allow=gsm` + `allow=ulaw`. Browsers
(JsSIP) don't do gsm by default. Set `codecs_list='ulaw,alaw'` for gs103/gs104 (+ rebuild
flag) so the endpoints offer PCMU/PCMA, which JsSIP and the carrier gateway both support.

### Proof the route works (tcpdump on the wire, 11:53:50)

```
Out  78.17.72.209:5060 → 69.197.176.87:5060  INVITE sip:0201234567892@69.197.176.87
In   69.197.176.87 → …                        SIP/2.0 100 Trying
In   69.197.176.87 → …                        SIP/2.0 404 Not Found   (test number, not real)
Out  …                                        ACK
h@default AGI: call_log--HVcauses … SIP 404 Not Found   (FastAGI on :4577 handled it)
```

Full chain verified: `[default]` → `_020X.` (extensions-vicidial.conf:174) → AGI call_log →
`Dial(PJSIP/0201234567892@Cloak020)` → INVITE out with **full digits incl. 020 prefix** →
gateway answered 100/404 → hangup-handler AGI ran. The gateway is alive and answers every
OPTIONS qualify (200 OK, RTT ~124 ms). A real `020…` number will ring/answer instead of 404.

### Curiosities / notes found along the way

- **CLI `channel originate PJSIP/Cloak020/<num>` fails with "invalid URI" even though the
  production path works.** A test artifact of channel-originating without an originating
  channel; the real path (Dial() inside a call, i.e. every ViciPhone call) works — proven by
  pcap. Don't use bare CLI channel-originate to judge this trunk.
- WSS endpoint: SIP-over-WebSocket is served by Asterisk's HTTPS server at
  `wss://calling.cloakshield.info:8089/ws` (path must be `/ws`; `/websocket` → 404).
  TLS cert = Let's Encrypt via acme.sh. firewalld `asterisk` service already includes
  tcp/8089 and `rtp` includes 10000-20000/udp — externally reachable (101 Switching
  Protocols confirmed via public IP).
- `viciphone.php` "encryption check" passes even with no Referer (falls back to
  `https://viciphone.com`), so opening the page directly in a tab is fine.
- `vicidial_log` only gets rows when the call carries VICIDIAL campaign variables (set by
  vicidial.php dialing flows). Raw route calls from the softphone context complete fine but
  log nothing — expected, not a fault.
- `FastAGI_log.pl` (SCREEN `ASTfastlog`) serves `agi://127.0.0.1:4577/call_log` — verified live.
- Asterisk runs in `screen -L -S asterisk` with verbosity 18 (`systemctl` shows "inactive" —
  normal for this install).

### Ready-to-use softphone URLs (WsPath = wss://calling.cloakshield.info:8089/ws)

- gs103: `https://calling.cloakshield.info/agc/ViciPhone/src/viciphone.php?phone_login=Z3MxMDM=&phone_pass=VmljaTEwMyE=&server_ip=NzguMTcuNzIuMjA5&options=LS1XRUJTT0NLRVRVUkx3c3M6Ly9jYWxsaW5nLmNsb2Frc2hpZWxkLmluZm86ODA4OS93cw==`
- gs104: `https://calling.cloakshield.info/agc/ViciPhone/src/viciphone.php?phone_login=Z3MxMDQ=&phone_pass=VmljaTEwNCE=&server_ip=NzguMTcuNzIuMjA5&options=LS1XRUJTT0NLRVRVUkx3c3M6Ly9jYWxsaW5nLmNsb2Frc2hpZWxkLmluZm86ODA4OS93cw==`

(base64 of `gs103`/`gs104`, `Vici103!`/`Vici104!`, `78.17.72.209`, and
`--WEBSOCKETURLwss://calling.cloakshield.info:8089/ws`.)

---

## 7. Failed call to 19094040795 — investigation & resolution (2026-12-13, third pass)

### Symptom

User dialed `19094040795` / `0209094040795` from the gs103 ViciPhone → call came back
"rejected" almost immediately. `02019094040795` via the route took ~19 s then
`404 Not Found`.

### What the gateway actually is

`Server: VOS3000 V2.1.8.05` — a VOS3000 softswitch at 69.197.176.87, **IP-authenticated**
(no 401 challenge on INVITE; the 401s in the logs are SIP-scanner noise against unrelated
REGISTERs from 199.195.250.193). OPTIONS qualify answers 200 OK every 15 s.

### Digit-format matrix (SIP logger, 12:29–12:31 UTC)

| Digits sent (To:)    | Gateway response       | Meaning |
|----------------------|------------------------|---------|
| `02019094040795`     | 100 → **404** (19.1 s) | route matched, downstream attempt failed |
| `19094040795`        | 100 → **404** (128 ms) | route matched |
| `0019094040795`      | 100 → **404** (2 ms)   | route matched |
| `9094040795`         | 100 → **480** (3 ms)   | no route |
| `0119094040795`      | 100 → **480** (3 ms)   | no route |
| `0209094040795`      | 100 → **480** (141 ms) | no route |
| `020019094040795`    | 100 → **480** (170 ms) | no route |

VOS3000 has routes for `0201…`, `1909…`, `0019…` prefixes; anything else gets an instant
480. **The `020` + 11-digit format was always correct** — no digit rewriting needed.

### Root cause — anonymous caller ID

Every INVITE (user's calls and all CLI tests) went out with **no numeric CLI**: the gs103
endpoint has `callerid = "Client Agent 03" <>` (name, no number) and the Cloak020 trunk
endpoint has `callerid: <unknown>` / empty `from_user`. The carrier's downstream rejects
CLI-less calls → 404. Proof — the identical INVITE with a numeric CID attached:

```
INVITE sip:02019094040795@69.197.176.87
From: <sip:19094040795@78.17.72.209>
→ 100 Trying → 180 Ringing → 180 → 200 OK → ACK
hangup: cause 16 (NORMAL_CLEARING), ANSWER, 53 s dial / 42 s talk  (12:41 UTC)
```

(The earlier 12:35 manual-CID test was answered too: cause 44 after 188 s of talk.)

### Fix 4 — CID fallback in the carrier route (permanent, stored in DB)

`vicidial_server_carriers.dialplan_entry` (carrier `CLOAK020`) now reads:

```
exten => _020X.,1,AGI(agi://127.0.0.1:4577/call_log)
exten => _020X.,n,ExecIf($["${CALLERID(num)}" = ""]?Set(CALLERID(num)=19094040795))
exten => _020X.,n,Dial(PJSIP/${EXTEN}@Cloak020,60,To)
exten => _020X.,n,Hangup()
```

A call that already carries a numeric CID (campaign outbound with real CLI) keeps it; only
CLI-less calls get the fallback. Rebuilt via `servers.rebuild_conf_files='Y'` (keepalive,
~85 s); verified in `/etc/asterisk/extensions-vicidial.conf:174-177` (byte-clean quotes)
and `dialplan show 02019094040795@vicidial-auto-external` (4 priorities).

**TODO (cosmetic/billing):** the fallback `19094040795` is a placeholder proven acceptable
to the carrier (test call answered with it as CLI). When CloakShield provides a real
outbound DID/CLI for this route, swap it:

```sql
UPDATE asterisk.vicidial_server_carriers
   SET dialplan_entry = REPLACE(dialplan_entry,
       'Set(CALLERID(num)=19094040795)', 'Set(CALLERID(num)=<REAL-DID>)')
 WHERE carrier_id='CLOAK020';
UPDATE asterisk.servers SET rebuild_conf_files='Y';   -- wait ~85 s for keepalive
```

### Rollback of Fix 4

```sql
UPDATE asterisk.vicidial_server_carriers SET dialplan_entry =
'exten => _020X.,1,AGI(agi://127.0.0.1:4577/call_log)
exten => _020X.,n,Dial(PJSIP/${EXTEN}@Cloak020,60,To)
exten => _020X.,n,Hangup()' WHERE carrier_id='CLOAK020';
UPDATE asterisk.servers SET rebuild_conf_files='Y';
```

### Misc notes from this pass

- `servers` PK is `server_id` (`vicibox12`), not `id`; `vicidial_server_carriers` PK is
  `carrier_id` (`CLOAK020`) — route lives in `dialplan_entry`, trunk sections in
  `account_entry`.
- SQL containing `$["…"]` through bash: use a quoted heredoc (`<<'EOF'`) with single-quoted
  SQL strings; `mysql -e "…"` with double-quoted SQL strings breaks on the inner quotes.
- sshx.py runs: don't start another foreground command in the same terminal while a long
  diag is running — it closes the previous command and kills the SSH session mid-script
  (happened once; the remote script died before its cleanup section). Poll with reads.
- The §6 statement "a real `020…` number will ring/answer instead of 404" was *almost*
  right — the 404 on the real number was the anonymous CLI, not the digits.
- User dials without the `020` prefix still need it: only `_020X.` (plus carrier routes
  `1909…`/`0019…` seen at the gateway, but no local `[default]` pattern for bare US
  numbers) reaches the trunk. Dial `020<number>` from ViciPhone.

### Round 2 — softphone retry gets 480 (13:08) — CLI normalization fix

After Fix 4, the user redialed `02019094040795` from the gs103 ViciPhone UI →
`Rejected (480 - Temporarily Unavailable)` in ~150 ms. The pbx trace (C-00000009,
13:08:56) showed why:

```
Executing [02019094040795@default:2] ExecIf(..., "0?Set(CALLERID(num)=19094040795)")
```

Condition **0** — the softphone INVITE carried a *non-empty* caller ID (JsSIP From is
`sip:gs103@…`; the ViciPhone UI also shows an `18889092` field), so the `= ""` test never
fired, the gateway received a junk CLI, and VOS3000 answered 480 instantly. The 12:41 CLI
test had an *empty* CID → ExecIf fired → 200 OK. Empty CLI and junk CLI were two different
failure modes of the same root cause.

**Fix 4b (permanent):** normalize instead of fill-only-when-empty — overwrite any CLI
shorter than 10 digits (covers empty, `gs103`, `18889092`; preserves real 11-digit NANP
CLI):

```
exten => _020X.,n,ExecIf($[${LEN(${CALLERID(num)})} < 10]?Set(CALLERID(num)=19094040795))
```

Applied via `REPLACE()` on the same `dialplan_entry` row; keepalive rebuilt it
(`extensions-vicidial.conf:175`), `dialplan show` confirms 4 priorities, and the SIP
logger was left **on** to capture the next softphone attempt (the From header will reveal
the exact CLI gs103 sends).

Operational notes from this round:

- `sshx.py` buffers the *entire* remote output in memory and prints at the end — the
  `> diagNN.txt` file stays 0 bytes until the script finishes (`python -u` does not help).
- Any new foreground command in the harness terminal closes the running sshx session
  mid-script. Poll with file reads only until `--- EXIT:` appears.
- `exec_command(timeout=120)`: keep silent gaps (sleeps) under ~120 s or the channel
  read times out.

### Round 3 — still 480 after Fix 4b: the gateway changed state between 12:41 and 13:08

Fix 4b verifiably works. The 13:19:39 and 13:20:38 softphone calls show
`ExecIf(..., "1?Set(CALLERID(num)=19094040795)")` — condition **1** — and the gateway
INVITE went out as `From: "gs103" <sip:19094040795@78.17.72.209>` / `To:
<sip:02019094040795@69.197.176.87>`. Correct digits, correct CLI — VOS3000 still answered
**480 in ~150 ms**. (Phone-side INVITE is `From: "gs103" <sip:gs103@…>` over WSS from
192.0.2.199 — the display name rides along, but that turned out to be irrelevant, below.)

**Decisive experiment (13:23–13:25 UTC).** Re-ran the exact 12:41 success recipe:
`originate Local/02019094040795@default application Wait(10)&Hangup() 35` (empty CID →
ExecIf fires → no display name). The INVITE is **byte-structurally identical** to the 12:41
one that got 200 OK — both 1001 bytes, same headers, same SDP (PCMU/8000 + telephone-event,
Content-Length 237); only branch/tag/Call-ID/CSeq/RTP port differ:

| UTC time | INVITE to 69.197.176.87 | Response |
|----------|------------------------|----------|
| 12:41:02 | 1001 bytes, `From: <sip:19094040795@78.17.72.209>` | 100 → 180 (SDP from downstream media GW **158.69.133.134**) → **200 OK**, answered, cause 16, 42 s talk |
| 13:23:58 | 1001 bytes, identical structure | 100 → **480 in 12 ms**, bare: `Content-Length: 0`, no `Reason:`, no `Warning:` |

Follow-up probes at 13:25: fake number `02019095551234` → **480 instant**; real number
again → **480 instant**. Before 13:00 the same `0201…` digits produced 404s *after a ~19 s
downstream attempt*; after 13:00 everything gets an instant 480 — VOS3000 no longer even
attempts the call. Meanwhile OPTIONS `Cloak020 → 69.197.176.87` keeps answering 200 OK
(trunk up, RTT ~127 ms, contact Avail), the box has **no other usable carrier** (CLOAK020
is the only real route — the rest are stock `_91999NXXXXXX` examples), and no call on the
box got past NOANSWER since 13:00.

**Conclusion:** the remaining failure is 100 % gateway-side (VOS3000 at 69.197.176.87),
state change between 12:41 and 13:08 UTC. Our dialplan/CID/digits are proven byte-identical
to a call that connected. Candidates, most likely first:

1. Route/gateway **time-group schedule** flipped at ~13:00 UTC (VOS3000 time groups).
2. **Downstream gateway pool** (media side 158.69.133.134) down, or all channels busy.
3. **Account balance / credit** or a concurrent-channel limit on the VOS3000 side.
4. (Least likely) anti-fraud throttle/blacklist of 78.17.72.209 after the 12:29–12:41 test
   barrage (OPTIONS still 200 argues against it).

**Monitoring in place:** detached probe loop on the box (pid 4550, `nohup /tmp/probe.sh`)
originates `02019094040795@default` every ~2.5 min for 2 h (until ~15:26 UTC) appending to
`/tmp/probe.log`; first entry `13:26:29 cause=SIP 480 Temporarily Unavailable`. The log
will show the recovery time and any pattern. Cleanup afterwards: `pkill -f probe.sh`, and
`asterisk -rx 'pjsip set logger off'` when done diagnosing.

**Escalation to CloakShield / carrier** (only they can see inside the VOS3000). Ask them to
check, for gateway CLOAK020 / calls from 78.17.72.209 after 12:41 UTC on 2026-12-13:

- CDR / gateway-log **release cause** per attempt (the bare 480 hides it),
- route & gateway **time-group** settings — anything starting/ending at 13:00 UTC,
- downstream gateway status and channel availability (158.69.133.134 pool),
- account balance / credit and the concurrent-call limit for our IP,
- any anti-fraud blacklist entry for 78.17.72.209.

### Round 4 — final diagnosis: VOS3000 route-matched but downstream dead → 480 (13:25–13:46 UTC)

Extra evidence gathered in round 4 (softphone retries at 13:33 / 13:36, new 1888820240 field
on ViciPhone, probes 13:26–13:44):

1. **All softphone attempts hit the fixed route.** Every one went through
   `ExecIf(..., "1?Set(CALLERID(num)=19094040795)")` — condition **1**, correct digits,
   correct CLI, no display-name junk. Fix 4b is confirmed working; nothing on the box changes
   the outcome.
2. **Probe loop never recovered** — 480 on every attempt 13:26:29 → 13:44:00 (~20 probes,
   every 150 s). Not transient, not anti-fraud throttle (a throttle wouldn't be this stable).
3. **Discriminator probes** (temp `[probetest]` context, removed afterwards):

   | Dialed (13:37–13:45) | Result |
   |----------------------|--------|
   | `02019094040795` (real) | 100 → **480 in ~12 ms** |
   | `02019095551234` (fake digits) | 100 → **480 in ~12 ms** |
   | `19094040795` (bare, no `020`) | 100 → **404 in ~120 ms** |
   | `0019094040795` (double-0 prefix) | 100 → **404 in ~220 ms** |

   The VOS3000 routing table **matches on the leading `020`** — anything starting `020` is
   accepted (480), everything else gets 404 in ~120 ms. The same `0201…` digits that took the
   ~19 s downstream path at 12:41 (180 Ringing, SDP from 158.69.133.134, answered) now take
   the fast-fail 480 path. So `020` is the **right prefix** (no dial-plan change needed) —
   the *route itself* changed behavior: its destination gateway(s) stopped answering, and
   VOS3000 maps that to a bare 480 with no `Reason:` header.

**This closes the "change what we send" question:** prefix probes prove the `020`-prefix is
still the only recognized routing pattern, and the `020` route is the one that's broken.
There is no alternative dial format that could route around it.

**FINAL VERDICT — once and for all:** everything on the PBX side is proven correct:

- digits (`02019094040795` — the only pattern VOS3000 routes at all),
- caller ID (normalized `19094040795`, condition-1 ExecIf),
- INVITE structure (byte-identical to the 12:41 answered call, 1001 bytes),
- trunk health (OPTIONS → 200 OK every ~30 s, RTT ~127 ms, contact Avail),
- and the failure is reproducible from **three different sources** (softphone, CLI
  originate, probe loop) with **zero** calls failing on the box itself.

The **only** remaining fault is inside the CloakShield VOS3000 (69.197.176.87): its `020`
route no longer reaches a live downstream gateway (was 158.69.133.134 pool). Time-group
schedule flip, dead downstream pool, exhausted channels/credit, or a per-destination
anti-fraud block — indistinguishable from outside; only their gateway CDRs show the real
release cause.

**What to send CloakShield (short version):**

> Gateway/route `CLOAK020` (trunk from 78.17.72.209, SIP to 69.197.176.87, account
> `cloak020`): INVITEs for prefix `020…` were answered 180/200 via downstream media
> 158.69.133.134 until 12:41 UTC on 2026-12-13. Since ~13:00 UTC every `020…` INVITE gets
> `100 → 480 Temporarily Unavailable` in ~12 ms (no Reason header), while non-`020` digits
> get 404. Please check the route's release cause, time-group schedule, downstream gateway
> pool status/channel count, account credit, and any fraud-block on 78.17.72.209.

**Cleanup status:** `[probetest]` context removed from `extensions.conf` + dialplan reloaded
(verified: "There is no existence of 'probetest' context"); `_020X.` route intact. Remaining:
after CloakShield confirms recovery → `pkill -f probe.sh` (stop when `/tmp/probe.log` shows
200/answered), `asterisk -rx 'pjsip set logger off'`, and optionally trim the probe script.
If the probe log goes red→green while you idle, that's the recovery timestamp to quote in the
ticket.

## 8. User-settable outbound Caller ID (CLI) on the ViciPhone webphone (2026-12-13, fourth pass)

### Goal
Let the agent choose the outbound CLI **from the phone itself** instead of every INVITE always
going out with the fixed `9094040795` fallback (Fix 4/4b). Dial format: **11-digit CLI + `*` +
`020…` destination**, e.g. `19094040795*02012125551212`.

### Architecture (all primitives empirically verified on the box)
- **Asterisk string functions:** `${CUT(...)}`, `${T#*}`, `${T%*}` all return **empty** on this
  box (broken build/config); only fixed-width substring `${EXTEN:0:11}` / `${EXTEN:12}` works
  (same op the voicemail route uses via `${EXTEN:14}`). Hence the rigid `XXXXXXXXXXX*020X.`
  pattern — no delimiter parsing anywhere.
- **JS side** (`src/js/vici_phone.js`):
  - `vp_init_cli()` — prefill from base64 `?cli=` URL param (persists to `localStorage.vp_cli`),
    else from `localStorage`; writes into `#cli` field.
  - `vp_set_cli()` — sanitizes the field to digits, 10 digits ⇒ prepend `1`, requires 11,
    stores in `myCli` + `localStorage`. Bound to `#cli_set` click **and** `#cli` change.
  - `dialNumber()` — if CLI resolves to 11 digits, builds invite target
    `<CLI11>*<digits>` (so the whole thing travels as the request URI); else legacy path
    (digits only, Fix 4b fallback applies as before).
- **Dialplan** (`/etc/asterisk/extensions-vicidial.conf`, context `vicidial-auto-external`,
  inserted before the existing `_020X.` route):
  ```
  exten => _XXXXXXXXXXX*020X.,1,AGI(agi://127.0.0.1:4577/call_log)
   same => n,NoOp(VP-CLI: caller=${CALLERID(num)} target=${EXTEN})
   same => n,Set(CALLERID(name)=)
   same => n,Set(CALLERID(num)=${EXTEN:0:11})
   same => n,Dial(PJSIP/${EXTEN:12}@Cloak020,60,To)
   same => n,Hangup()
  ```
  Longer pattern matches first, so the legacy `_020X.` fallback is untouched.
- **HTML** (`src/vp_template.php`, lines 58–59, inside `#dial_control` after the Dial button):
  `<input id="cli" maxlength="16" placeholder="CLI">` + `<button id="cli_set">CLI</button>`.
  `src/index.html` is only the "thank you" page — no change needed.
- **CSS** (`src/css/default.css` lines 442–443): `#cli` flex-grow input, `#cli_set` compact
  button; `#controls` height 147→172 px, `#dial_control` 39→64 px flex row,
  `#audio_control` top 99→124 px. No collision with the dialpad (left:264px).

### Verification (all live, 17:05 UTC)
| Check | Result |
|---|---|
| `dialplan show 19094040795*02012125551212@vicidial-auto-external` | resolves to VP-CLI block (4 apps) |
| `dialplan show 02012125551212@vicidial-auto-external` | legacy `_020X.` fallback intact |
| Served page (`curl viciphone.php?phone_login=Z3MxMDM=…`) | `#cli` input + `#cli_set` button present |
| Served JS (`node --check` on the fetched file) | **syntax OK**; `vp_init_cli` L34, call L215, listeners L218/220, `vp_set_cli` L224 |
| Served CSS | `#cli` / `#cli_set` rules present (L442–443) |
| `php -l vp_template.php` | no syntax errors |

### Gotchas found & fixed during the pass
1. **Missing `vp_init_cli` definition** — the earlier patch had inserted the *call*
   (`myCli = vp_init_cli();`) but the function definition never landed, which would have thrown
   a `ReferenceError` at page init and bricked the webphone. Fixed 17:05 UTC by inserting the
   definition after the `var myCallUri = false;` anchor (idempotent: skipped if already present).
2. **DB creds confirmed** — `/etc/astguiclient.conf`: `VARDB_user => cron`,
   `VARDB_pass => 1234`, database **`asterisk`** (not `vicidial`). Note the `=>` format:
   extract with `sed 's/.*=> *//'`.
3. **`vicidial_list.lead_cli_code` does not exist** in this schema (`SHOW COLUMNS` → empty) and
   no `.pl` in `/usr/share/astguiclient` references it — the planned DB flag update is moot.
4. **Rebuild mechanism** — keepalive (`ADMIN_keepalive_ALL.pl`, cron every minute) reads
   `servers` table: `generate_vicidial_conf='Y'`, `rebuild_conf_files='N'`,
   `custom_dialplan_entry=NULL`. No script greps for the literal string
   `generated-extensions-vicidial`; the generated file is rewritten only when a rebuild is
   triggered. **Risk:** a future `rebuild_conf_files='Y'` regenerates
   `extensions-vicidial.conf` from the DB and would **drop the VP-CLI block**. Mitigation when
   that happens: re-insert the block (script in §8 backup list) or migrate it into
   `servers.custom_dialplan_entry` after verifying the injection format.
5. **Remote exec pattern** (for the record): `sshx.py @cmd.txt` output is only flushed at exit;
   launching via `start /b` or a plain foreground command gets killed when the terminal recycles.
   Working pattern: `run.vbs` (WScript.Shell `Run …, 0, False`) → detached `cmd /c python sshx.py
   @cmd.txt > diagNN.txt 2>&1`, then poll `diagNN.txt`. Never `taskkill` python — it also kills
   the LLM host process.

### Backups (suffix `.bak_20261213_cli`)
`vici_phone.js`, `default.css`, `extensions-vicidial.conf`, `generated-extensions-vicidial`
(+ `vp_template.php` patched in place; original recoverable from the VSAGC source tree).

### How to use / test
1. Open the gs103 softphone URL (hard-refresh, Ctrl+F5 — JS/CSS changed).
2. Type the CLI in the new **CLI** field (e.g. `9094040795` → auto-prefixed to `19094040795`),
   click **CLI** (or just leave it — it persists in localStorage).
3. Dial `02012125551212` → invite goes out as `19094040795*02012125551212`; dialplan strips the
   CLI, sets `CALLERID(num)=19094040795`, dials `02012125551212@Cloak020`.
4. Or prefill via URL: append `&cli=` + base64 of the 10/11-digit CLI to the viciphone.php URL.
5. Confirm on the wire: `grep 'VP-CLI' /var/log/asterisk/full` shows the NoOp with caller/target;
   terminating party should see the chosen CLI instead of `9094040795`.
   (Note: until CloakShield's `020` route recovers from the §7 Round-4 480 state, the call will
   still fail downstream — but the INVITE's From/CLI header is what we're testing.)

### Rollback
Restore the four `.bak_20261213_cli` files, remove the two lines from `vp_template.php`,
`asterisk -rx 'dialplan reload'`. Nothing else was changed.

### Round 2 — CLI field was invisible + wrong-field confusion (17:29 UTC)
User typed `18889098888` into the **right-hand `#dtmf_digits` field** (the one next to "Send" —
that field is *in-call DTMF only*; dialpad keys actually append to the main `#digits` field),
so the CLI path never ran and the far end saw the `9094040795` fallback. Meanwhile the `#cli`
input itself was rendered ~15 px wide and half-hidden: `#dial_control` was `display:flex` but
`#digits` is 176 px and `#dial` is `position:absolute`, squeezing `#cli` (flex:1) under the dial
button. Fixes (both idempotent, verified served):
- **CSS**: replaced the flex block with a deterministic two-row absolute layout —
  `#digits` (4,6) + `#dial` (190,0) on row 1, `#cli` (4,37, 172×22) + `#cli_set` (184,37, 44×24)
  on row 2; `#dial_control` height 64 px, `#audio_control` top 124 px unchanged.
- **JS**: `dialNumber()` now also accepts **`CLI*DEST` typed directly into the main digits
  field** (splits on `*`, copies part 0 into `#cli`, rest becomes the destination) — so
  `18889098888*02012125551212` in the main field works with no CLI field needed.
- Served-JS re-verified with `node --check` (OK); served CSS contains the new rules (L444–445).

**Usage (two equivalent ways):**
1. Type the CLI (e.g. `18889098888`) in the **small field under the number field** (label
   placeholder "CLI"), click **CLI**, then type the destination (`02012125551212`) in the main
   field and press the green dial button.
2. Or type `18889098888*02012125551212` straight into the main field and dial.
The CLI persists in `localStorage` between sessions; a 10-digit CLI is auto-prefixed with `1`.

### Round 3 — CLI feature proven working; gateway rejects non-provisioned CLI (17:45 UTC)
User reported the far end still showed `9094040795`. The 484 MB `messages` log (SIP logger
left **on** in §7 Round 3; note: there is **no `/var/log/asterisk/full`** on this box) plus
the raw SIP capture settled it:

| Time (UTC) | Call | Digits / CLI | Gateway response |
|---|---|---|---|
| 17:33:02 | C-0000004e | `02013479519529`, no CLI → fallback `19094040795` | **200 OK, ANSWER**, ~29 s talk, cause 16 — far end displayed `9094040795` (correct for a CLI-less call) |
| 17:35:32 | C-0000004f | `18889097788*02019094040795` → VP-CLI block, `CALLERID(num)=18889097788` | INVITE `From: <sip:18889097788@78.17.72.209>` + `Remote-Party-ID: <sip:18889097788@…>` → 100 Trying → **603 Decline** (cause 21 CHANUNAVAIL) |
| 12:41 (§7) | — | same dest `02019094040795`, `From: 19094040795` | **200 OK, answered** |

**Verdict:** phone → dialplan → Asterisk is provably correct (From **and** RPID carry the
custom CLI). The VOS3000 at 69.197.176.87 answers calls whose CLI equals the account's
provisioned DID (`19094040795`) and **603-Declines any other CLI** — carrier CLI
anti-spoof/whitelist. Same dest, same route, only the CLI differs between connect and decline.

**Escalation text for CloakShield:**
> Gateway/route CLOAK020 (VOS3000 69.197.176.87, account `cloak020`, trunk from 78.17.72.209),
> 2026-12-13: 17:33 UTC INVITE To `02013479519529` From `<sip:19094040795@78.17.72.209>` → 200 OK;
> 17:35:32 UTC INVITE Call-ID `1fa92b5e-3963-4cac-9abe-d2d225ed7aeb` To `02019094040795`
> From `<sip:18889097788@78.17.72.209>` + RPID 18889097788 → **603 Decline**.
> Please authorize CLIs `18889098888` / `18889097788` for outbound on this route (VOS3000
> caller-number / CLI-whitelist / anti-fraud setting) or enable CLI passthrough from the
> inbound From/RPID.

**Retest after their change:** set the CLI in the field (or type `18889098888*<dest>`), dial,
then `grep -a 'HVcauses' /var/log/asterisk/messages | tail -3` — expect `16 ANSWER`, not 603.

Housekeeping notes: `pjsip.conf` includes only `pjsip-vicidial.conf` (no `pjsip_custom.conf`);
the `?v=20261213b` cache-bust was applied to `vp_template.php` (JS ref; CSS link in the
template differs in form — CSS is served fresh once the JS-tag cache-bust forces a page
reload, and Ctrl+F5 covers it). `pjsip set logger` is still ON — turn off with
`asterisk -rx 'pjsip set logger off'` when done diagnosing (484 MB messages log).

---

## 9. Ten new ViciPhone users + GitHub push (2026-12-14)

### Created

**VICidial admin users** — `vicidial_users`, group `Agent`, `user_level` 1, plaintext `pass`
(matches the existing 1001–1004 convention; this schema has **no** `can_make_outbound_calls`
column — outbound is not gated per-user):

| user | admin pass | full_name | SIP login | SIP password |
|---|---|---|---|---|
| 1005 | agent1005 | Client Agent 05 | gs105 | Vici105! |
| 1006 | agent1006 | Client Agent 06 | gs106 | Vici106! |
| 1007 | agent1007 | Client Agent 07 | gs107 | Vici107! |
| 1008 | agent1008 | Client Agent 08 | gs108 | Vici108! |
| 1009 | agent1009 | Client Agent 09 | gs109 | Vici109! |
| 1010 | agent1010 | Client Agent 10 | gs110 | Vici110! |
| 1011 | agent1011 | Client Agent 11 | gs111 | Vici111! |
| 1012 | agent1012 | Client Agent 12 | gs112 | Vici112! |
| 1013 | agent1013 | Client Agent 13 | gs113 | Vici113! |
| 1014 | agent1014 | Client Agent 14 | gs114 | Vici114! |

`vicidial_users.phone_pass` set to each user's SIP password; `force_change_password=N`.

**Admin login (the "VICIdialer"):** `https://78.17.72.209/vicidial/welcome.php` — the
docroot `index.html` meta-refreshes there; `/agc/astguiclient.php` answers "astguiclient
is disabled on this system" (the classic `/vicidial/` skin is the entry point, `/agc/`
holds the script tree). All vhosts share DocumentRoot `/srv/www/htdocs`.

`welcome.php` is a frame redirector (TITLE "Welcome Screen"). The login form lives at
`/vicidial/vicidial.php` (field names `USER` / `PASS`, PHP session → `user_login.php`);
it renders on a 200 for any visitor, so curl can't distinguish a successful login. The
authoritative check is the schema: `vicidial_users` stores `pass varchar(100)` in the
plaintext convention this install uses (all 1001–1014 rows match; the `pass_hash`
column exists but is empty). Log in with the user/pass table above at
`https://78.17.72.209/vicidial/vicidial.php`.

**SIP endpoints** — 10 wizard blocks `gs105`–`gs114` appended to
`/etc/asterisk/pjsip_wizard-vicidial.conf`, byte-clones of the gs103 block except
username/password/callerid ("Client Agent NN")/mailbox/accountcode (transport-wss,
ICE+DTLS, ulaw+alaw, context `default`). Backup:
`pjsip_wizard-vicidial.conf.bak_20261214_users`. `module reload res_pjsip.so` →
all 12 gs endpoints live in `pjsip show endpoints` (gs103 kept its live registration
through the reload).

**`phones` rows** — `INSERT … SELECT` clones of the gs103 row (PJSIP, status AGENT,
active Y, `---ALL---`), then two sync fixes:
- `conf_secret = pass` — the wizard generator takes the registration password from
  **conf_secret** (§5 gotcha); fresh inserts would otherwise default to `test`.
- `codecs_list = 'ulaw,alaw'` — matches Fix 3 (§6). The manual wizard blocks already
  hard-code ulaw+alaw; this keeps a future regeneration consistent.

### Phone URLs (verified rendering over HTTPS, 2026-12-14)

Apache 302-redirects http→https, so use **https** (cert is for
calling.cloakshield.info — opening by IP shows a browser warning).

- Canonical (same shape as admin-generated links, base64 params):
  `https://78.17.72.209/agc/ViciPhone/src/viciphone.php?phone_login=<b64 user>&phone_pass=<b64 pass>&server_ip=<b64 78.17.72.209>&codecs=&options=<b64 WEBSOCKETURL…>`
  — ready-made per-user URLs in `diagnostics/urls_gen.txt`.
- Simple (plain params, no base64, no https-referer check):
  `https://78.17.72.209/agc/ViciPhone/src/vp_interpreter.php?cid_name=gs105&auth_user=gs105&password=Vici105%21&sip_uri=gs105%4078.17.72.209&ws_server=wss%3A%2F%2Fcalling.cloakshield.info%3A8089%2Fws`

curl-verified both entry points render
`var auth_user='gs105'; var password='Vici105!'; var ws_server='wss://calling.cloakshield.info:8089/ws'`.

### Placing a call

Open the user's ViciPhone URL → **register** → put an 11-digit CLI in the CLI field
(§8) → dial `020<number>` (the `020` prefix is required — §7). The gateway CLI
whitelist (§8 Round 3) still applies: only the provisioned DID connects until
CloakShield authorizes more CLIs.

### Notes

- No inbound direct-dial extensions were added for 105–114 (outbound was the ask).
  A future `rebuild_conf_files='Y'` would generate them from the `phones` rows — but
  would also drop the VP-CLI block (§8 gotcha 4).
- Rollback:
  `DELETE FROM vicidial_users WHERE user BETWEEN '1005' AND '1014';`
  `DELETE FROM phones WHERE extension IN ('gs105','gs106','gs107','gs108','gs109','gs110','gs111','gs112','gs113','gs114');`
  restore `pjsip_wizard-vicidial.conf.bak_20261214_users`, `module reload res_pjsip.so`.

### GitHub push

The previously blocked `git push origin main` completed once the GCM sign-in finished —
remote `main` = `726f3a8` (verified via `git ls-remote origin main`; `git status` in
sync). The PAT supplied on 2026-12-14 turned out to be unnecessary (GCM cache held
valid credentials); `git credential approve` through a cmd `echo` pipe fails stdin
parsing ("invalid credential line") — not needed. This round's captures
(`cmd65`–`cmd71`, `diag65`–`diag71`, `urls_gen.txt`) ship with this section.
---

# ADDENDUM — 2026-12-14: Manual-dial / login failure — ROOT CAUSE & FIXES

## Symptoms
1. Agent screen at `https://78.17.72.209/agc/vicidial.php` rejected the login:
   *"Sorry, your phone login and password are not active in this system"* (with `1003` typed into the **Phone Login** box).
2. Even with correct phone credentials, login then died at *"Sorry, there are no leads in the hopper for this campaign"*.
3. No calls could be placed from the agent screen.

## Root causes (all three had to be fixed)

### RC1 — Phone password mismatch (`Vici103!` vs `Vici103`)
- `phones.pass` contained `Vici103` (7 chars, no `!` — HEX `56696369313033`), but `vicidial_users.phone_pass` and the generated `/etc/asterisk/pjsip_wizard-vicidial.conf` `inbound_auth/password` contained `Vici103!`.
- `vicidial.php` agent login runs:
  `SELECT count(*) from phones,servers where login='gs103' and pass='<submitted>' and phones.active='Y' and phones.server_ip=servers.server_ip and active_agent_login_server='Y'` → returned **0**, producing the "phone login and password are not active" error.
- Note: the login screen's *first* box is **Phone Login** (the `phones` table login, i.e. `gs103`), NOT the agent user id (`1003`). Typing `1003` there can never match.

### RC2 — Empty hopper blocked agent login
- `vicidial_campaigns.no_hopper_leads_logins` was `N` and `vicidial_hopper` had **0 rows** for campaign 9001 → vicidial.php (line ~5481) emitted the "no leads in the hopper" campaign-login page. Manual dial does not actually need hopper leads, but this check ran anyway.

### RC3 — Manual-dial list 998 not attached to campaign 9001
- `vicidial_lists` row 998 ("Default Manual list") had `campaign_id='TESTCAMP'`, `active='N'`, and the hopper row inserted for testing had a bogus `lead_id=0`.

## Fixes applied (cmd139–cmd152, diag139–diag152)
| # | Fix | Where |
|---|-----|-------|
| 1 | `UPDATE phones SET pass=REPLACE(pass,'!','')` — all agent phones now `Vici103`…`Vici114` (no `!`) | `asterisk.phones` |
| 2 | `UPDATE vicidial_users SET phone_pass=REPLACE(phone_pass,'!','')` | `asterisk.vicidial_users` |
| 3 | `UPDATE vicidial_campaigns SET no_hopper_leads_logins='Y' WHERE campaign_id='9001'` | `asterisk.vicidial_campaigns` |
| 4 | `UPDATE vicidial_lists SET campaign_id='9001',active='Y' WHERE list_id='998'` | `asterisk.vicidial_lists` |
| 5 | Hopper row: `INSERT INTO vicidial_hopper (lead_id,campaign_id,status,list_id,...) VALUES (998,'9001','READY','998',...)` | `asterisk.vicidial_hopper` |
| 6 | `sed -i -E 's#(inbound_auth/password=Vici1[0-9][0-9])!#\1#g' /etc/asterisk/pjsip_wizard-vicidial.conf` + `asterisk -rx "module reload res_pjsip.so"` — SIP auth now matches DB | pjsip_wizard-vicidial.conf |
| (earlier) | `vicidial_users.agentcall_manual='1'` for 1003–1005; `manual_dial_override='ALLOW_ALL'` for 9001 | DB |

## Verified end-to-end (diag145/149/152)
- Phone login `gs103 / Vici103` → 302 → agent login `1003 / agent1003 / campaign 9001` → **200, 976 KB agent screen** with `SendManualDial` ×12, `NeWManuaLDiaLBox` ×11, `Logout` ×73, no error markers.
- `vicidial_live_agents`: user 1003, campaign 9001, conf_exten **8600051**, extension `PJSIP/gs103`.
- `vicidial_user_log`: LOGIN events recorded (ids 5–7).
- Manual dial POST → `vicidial_manager` rows (action=Originate, Channel PJSIP/gs103, Exten 8600051) → Asterisk log: **`PJSIP/gs103-0000006a is ringing`** — the agent's softphone rang.
- `vicidial_user_dial_log` has APL entries; `pjsip show contacts` shows gs103 registered via wss from 106.222.227.209.
- Auth queries now return 1: vicidial.php variant (`active_agent_login_server='Y'`) and phone_only.php variant (`active_asterisk_server='Y'`).

## How the client logs in (correct procedure)
1. Go to `https://78.17.72.209/agc/vicidial.php`.
2. **Phone Login:** `gs103`  **Phone Password:** `Vici103`  → SUBMIT.
3. Agent stage: Login `1003`, Pass `agent1003`, Campaign `9001` → SUBMIT.
4. Agent screen loads with the **Manual Dial** box (campaign 9001, dial prefix `9`, manual-dial list 998).
5. ViciPhone softphone URL uses `phone_pass=VmljaTEwz` (base64 of `Vici103`, no `!`) — regenerated by Admin → Phones or by re-login.

## Notes / gotchas
- `vicidial_user_log` columns are `user,event,campaign_id,event_date,data,phone_login,extension` (not log_type/log_result).
- `vicidial_manager` columns: `man_id,uniqueid,entry_date,status,response,server_ip,channel,action,callerid,cmd_line_b..k`.
- `vicidial_hopper` has no `lead_phone`; lead data lives in `vicidial_lists` (keyed by `list_id`, no `lead_id` column in this build).
- Manager rows show status `DEAD` after execution in this build's queue view but the Originate demonstrably executed (phone rang) — `sendcron` daemon is not resident in `ps` output; Originate is handled inline by `AST_VDauto_dial_FILL.pl` / manager_send path.
- Campaign 9001 settings: dial_method=MANUAL, manual_dial_override=ALLOW_ALL, manual_dial_list_id=998, dial_prefix=9, no_hopper_leads_logins=Y.
---

## Outbound CLI actually works (diag 165–180) — dialNumber reorder + CLI confirm

Three stacked bugs made the CLI box look dead and the phone freeze at
"Attempting":

1. **INVITE fired before the CLI was read.** `dialNumber()` built
   `myCallUri` from the digits field and constructed `new SIP.Inviter`
   (line 407) — SIP.js freezes the request URI at construction — and only
   *afterwards* (lines 460–467) did the AGC CLI block read the CLI box and
   rebuild `myCallUri` as `CLI*DEST`. Nothing read the rebuilt URI, so the
   invite always went out as plain `020…` and the CLI was ignored. The
   Asterisk side was already correct: `extensions-vicidial.conf` route
   `_XXXXXXXXXXX*020X.` takes chars 0–10 as `CALLERID(num)` and dials
   `${EXTEN:12}` via `PJSIP/…@Cloak020`.
2. **CLI button had zero feedback.** `vp_set_cli()` only did
   `debugOut()` into the hidden `#debug` div (visible only with `DEBUG` in
   the URL). Fixed: repaint the CLI input, flash `CLI loaded: <num>` in
   `reg_status` for 5 s (diag175).
3. **Stacked cache-busters.** The `?v=` is hardcoded in `vp_template.php`
   (served via `vp_interpreter.php`); apache access_log showed the browser
   had only ever fetched `?v=20261213b` — every "still broken" test ran
   old JS. Bumped a/b/c until served content verified by curl.

Fix (diag178, restore-from-`.bak177` after diag177's empty-slice move
duplicated a 1073-byte chunk — caught by `function dialNumber` count 2 vs
1): move Inviter creation + listeners + `.invite()` to fire **after** the
CLI block (`VP-MOVE-DONE` marker). Invite errors now surface as
`CALL ERR: …` / `REQ ERR: …` in the status box.

Final state, byte-identical captures in this folder:

| file | server path | size | md5 |
|------|-------------|------|-----|
| `vici_phone_20261214c.js` | `/srv/www/htdocs/agc/ViciPhone/src/js/vici_phone.js` | 37267 | `79b50502b989e702ed50ad0dc679fdd8` |
| `vp_template_20261214c.php` | `/srv/www/htdocs/agc/ViciPhone/src/vp_template.php` | 6651 | `30508341c346f07ae71391c058ae6a9b` |

`vici_phone_cli_fix.diff` = unified diff vs the pre-fix served capture
(`vp_served2.js`): CLI-loaded notice + `vp_cli_flash`, `CLI*DEST`
passthrough in the digits field, and the Inviter/invite reorder. Server
backups: `.bak167 .bak175 .bak177`, `.bad177` (diag177 casualty).
---

## diag181–188 (Dec 15): "Unregistered / stuck at Initializing" — legacy `!` password in an old phone tab

**Symptom:** after shipping the CLI/outbound-dial fix, ViciPhone showed
"Unregistered" (or sat at Initializing). First suspect was the JS reorder.

**Ruled out:**
- `node --check vici_phone_20261214c.js` → clean (node v26.13.1); the browser
  had already loaded the new page (sounds + `conf_exten_check` polls at 08:52).
- WSS transport healthy: asterisk listening on 8088/8089, `transport-wss`
  bound, REGISTERs arriving from the user's IP (106.222.227.209).
- gs103 endpoint/AOR intact (max_contacts=1, no stale contact).

**Root cause — credential mismatch, not JS:**
- Asterisk log: `Request 'REGISTER' from '"gs103"' … Failed to authenticate`
  (08:42–08:43 ×3). Last successful gs103 registration: Dec 14 21:48.
- Brute-forced the phone's digest responses offline (`bf183.py`, MD5 qop=auth
  over realm/uri/nonce/cnonce from the log): both REGISTERs match password
  **`Vici103!`** — the legacy form with `!`.
- Server side had all been normalized to **`Vici103`** on Dec 14: wizard conf
  line 19 (diff vs `.bak_20261214_users` confirms), phones DB, vicidial_users,
  and the rendered agent page (`var phone_pass = 'Vici103';`).
- The user's phone tab/bookmark predated Dec 14 and embeds `Vici103!` —
  exactly the "OLD URL with Vici1xx!" case AGENTS.txt warned about.

**Fix (server-side hardening, diag187):** strip a legacy trailing `!` where
the password is ingested, so old bookmarks/tabs work forever:
- `viciphone.php`, after base64 decode: `$phone_pass = rtrim($phone_pass, "!");`
- `vp_interpreter.php`, after get_post: `$password = rtrim($password, "!");`
Backups `.bak20261215`; `php -l` clean. Curl render tests: old
`password=Vici103%21` URL, old base64 `VmljaTEwMyE=` URL, and clean `Vici103`
URL all render `var password = 'Vici103';`.

Byte-identical captures in this folder (pulled via `pull188.py`):

| file | server path | size | md5 |
|------|-------------|------|-----|
| `vp_interpreter_20261215.php` | `/srv/www/htdocs/agc/ViciPhone/src/vp_interpreter.php` | 1438 | `5d25739d9884091662dddd3c57dbaa69` |
| `viciphone_20261215.php` | `/srv/www/htdocs/agc/ViciPhone/src/viciphone.php` | 7401 | `55b4d4788623815c9698ab65281a009a` |

**Client remedy:** reload the stuck phone tab (F5) — or reopen the AGENTS.txt
URL. SIP.js re-REGISTERs on load with `Vici103`; status box goes to
Registered. (Without a reload it would otherwise wait out the 600 s reg expiry.)

### diag189 — why the tab was STILL stuck after the rtrim fix

The phone tab had never been reloaded. Timeline from `access_log` +
`messages` + `ss`:

- 08:43:15 — last browser fetch of `viciphone.php?...phone_pass=VmljaTEwMyE=`
  (the OLD `!` URL), i.e. **15 min before** the 08:58 rtrim patch went in.
  Page embedded `var password = 'Vici103!'`.
- 08:43:17 — REGISTER challenge auth failed (`Failed to authenticate`,
  port 20654). SIP.js `Registerer` gave up; the WSS transport stayed open
  (`ss`: `78.17.72.209:8089 <- 106.222.227.209:20654` still ESTABLISHED
  22 min later), so no reconnect ever re-triggered a REGISTER.
- 09:00+ — zero gs103 REGISTERs in `messages`; status box frozen
  ("Initializing..."/"Unregistered").
- Meanwhile the served page was already correct: curl of the exact old
  `!` URL at 08:58 and 09:05 rendered `var password = 'Vici103';`.

Lesson: a 403 on the FIRST REGISTER is terminal for that tab — SIP.js does
not retry, and a live WS socket means no reconnect-driven retry either.

### diag190 — registration watchdog in vici_phone.js (20261215a)

Server-side patch of `/srv/www/htdocs/agc/ViciPhone/src/js/vici_phone.js`
(backup `.bak190`), cache buster in `vp_template.php` bumped to
`?v=20261215a`:

- New `vp_reg_watchdog()` (inserted before `handleRegFailed`): every
  10 s (`setInterval` added in `initialize()`), if `myRegisterer` exists,
  not `incall`, and `myRegisterer.state != SIP.RegistererState.Registered`,
  and ≥20 s since the last attempt (`vp_reg_last_try`), it calls
  `myRegisterer.register()` again (routed through the existing
  `handleRegRegistering`/`handleRegFailed` handlers, whole body in try/catch).
- `handleRegRegistering()` now stamps `vp_reg_last_try = Date.now();` so
  an in-flight REGISTER is not raced by the watchdog.

Result: any REGISTER failure (bad password, 403, transient 5xx) self-heals
within ~20 s once credentials are correct — no tab reload needed.

Verification: full JS pulled as base64 → `vici_phone_20261215a.js`
(38 069 B, md5 `7073d745d2bf2722eaaa89f050e54ac5`), `node --check` clean;
served page for the old `!` URL shows `var password = 'Vici103';` and
`js/vici_phone.js?v=20261215a`.

**Remaining client step:** reload the phone tab ONCE (it predates both the
PHP patch and the watchdog JS). After that it should register immediately,
and any future failure self-heals.
### diag191–202 — "agent 1004 stuck, admin registers": the agent-screen webphone was never enabled (2026-12-15, ~09:38 UTC)

User report: login as agent 1004 → phone frozen at "Initializing"; login as
admin → registers. diag191:

- gs103 WAS registered (contact `sip:057a3h1s@106.222.227.209:30199`);
  gs104's endpoint existed but "Unavailable", **zero** REGISTERs from gs104
  all day (no auth fails either — it never even tried).
- messages 09:35:32: `Endpoint 'gs104': Could not create dialog to invalid
  URI 'gs104'. Is endpoint registered and reachable?` — the same second the
  agent screen loaded: vicidial's login-time Originate ringing gs104.
- access_log: `Z3MxMDQ=` (b64 of gs104) appears **0 times** all day; the
  09:36:14 phone-page fetch was a BARE `GET .../viciphone.php` with no query
  string; 09:10:24 was the full gs103 bookmark URL (registered 2 s later,
  `wp_register_active.gif`).

diag192–199 — how the agent screen is supposed to embed the phone:

- Bare `viciphone.php` (no params) renders `sip_uri='@'`, `auth_user=''`,
  `password=''`, `ws_server=''` → SIP.js never connects → frozen "Initializing"
  forever. (Bare `vp_interpreter.php` renders demo `100@192.168.0.100` /
  `wss://yourdialerurl.com/8089` values — different file, red herring.)
- No file outside `ViciPhone/src` references `viciphone` — the URL comes from
  the DB: `system_settings.webphone_url = /agc/ViciPhone/src/viciphone.php`.
- vicidial.php ~4677/5135–5300: on agent login SELECT the phones row by
  (login, pass); `is_webphone != 'Y'` → INSERT login Originate ringing the
  SIP endpoint; `='Y'` → build `$WebPhonEurl` = webphone_url + base64 params
  (extension, **conf_secret**, server_ip, options with `--WEBSOCKETURL` from
  `servers.web_socket_url`, `--SESSION<id>`, `--SETTINGS` from the
  VICIPHONE_SETTINGS container) → 460×500 right-panel iframe
  (`$webphone_location='right'`, echoed at line 24881 as `webphoneSpan`).
- **All 14 phones had `is_webphone='N'`** despite template_id=VICIphonePJSIP,
  conf_secret=Vici10x and the container being set up → the panel never
  rendered for ANY agent; the "phone" was a manually-opened bare-URL bookmark.

diag201 — FIX applied:

```sql
UPDATE phones SET is_webphone='Y' WHERE template_id='VICIphonePJSIP';
-- 12 rows changed (gs103..gs114)
```

Preconditions verified first: gs104 conf_secret=`Vici104` == wizard
`inbound_auth/password` (no "!"); `servers.web_socket_url =
wss://calling.cloakshield.info:8089/ws`; VICIPHONE_SETTINGS container intact
(lang strings, dialRegExten:1).

diag202 — simulated the exact iframe URL vicidial.php builds for 1004:
renders `cid_name='gs104'`, `sip_uri='gs104@78.17.72.209'`,
`auth_user='gs104'`, `password='Vici104'`, `ws_server=
'wss://calling.cloakshield.info:8089/ws'`, `auto_answer='1'`,
`vici_phone.js?v=20261215a`. `$webphone_content` echoed at line 24881.

Caveats:

- `aor/max_contacts=1`: a bookmark tab for the same extension + the agent
  screen iframe fight over the contact slot (watchdog re-registers every
  20 s → flapping). Close the extra tab.
### diag203–206 — "still stuck at Initializing" after the is_webphone fix: the browser never re-ran the login (2026-12-15 ~11:20 UTC)

User reported 1004 still frozen after the `is_webphone='Y'` UPDATE. diag203–206:

- Since 09:40 the only parameterized `viciphone.php?…` fetch was **my own curl
  test** (09:44:57). The user's browser fetches (09:49:01, 11:18:23, 11:18:33)
  were all **bare** `GET …/viciphone.php` with **no referrer** → manually
  opened/reloaded bookmark tabs, not iframes (iframes send the parent URL as
  Referer).
- `vicidial_session_data.webphone_url` empty for ALL sessions (1003/1004/1006)
  → the webphone block had never executed for anyone (all logins predate the fix).
- Real `vicidial.php` page loads today: last one **09:35:32** (POST 200,
  151 660 B = the 1004 agent screen). After that: only `conf_exten_check.php`
  POSTs every ~2 s (open-page poller) and `manager_send.php`.
- The 11:18:31 `Endpoint 'gs104': Could not create dialog` originate came from
  a **manager_send.php** POST in the same second — an open-page status action,
  not a fresh login (no APL row in `vicidial_user_dial_log` at 11:18; the APL
  row is 09:35:32 `8600053 default PJSIP/gs104`).
- Code path confirmed: `$is_webphone` assigned exactly once (`$row[73]`,
  line 4745) from the phones SELECT; gate at 5150
  `if (($is_webphone != 'Y') and ($is_webphone != 'Y_API_LAUNCH'))` → ring,
  else → build iframe. DB now: phones.pass='Vici104' == users.phone_pass=
  'Vici104', is_webphone='Y' → a fresh login WILL take the iframe branch.
- Standalone bookmark URL for gs104 verified (diag206): renders
  `cid_name='gs104'`, `password='Vici104'`, `ws_server='wss://
  calling.cloakshield.info:8089/ws'`.

Conclusion: nothing more to fix server-side — **the user must log out and log
back in (or hard-reload vicidial.php)** so the login flow rebuilds the panel,
or use the standalone URL. A stale tab can never acquire the panel because
`$webphone_content` is built server-side at login.
- `dialRegExten:1` → after registering the phone auto-dials its own SESSION
  conf exten (standard Vicidial webphone behaviour; not an error).
- The agent must re-login / reload vicidial.php so the console re-renders
  with the phone panel on the right.
### diag207–210 — gs104 registration CONFIRMED + "can all 15 agents log into one campaign?" (2026-12-15 ~11:35 UTC)

**gs104 webphone verified working end-to-end:** user re-logged in 11:26:56 →
`vicidial_session_data.webphone_url` stored the full parameterized URL
(phone_login=Z3MxMDQ=, phone_pass, server_ip, options with --SESSION8600053
and --SETTINGS) → iframe fetched with that URL → **`wp_register_active.gif`
at 11:26:59 (3 s)** → `pjsip show contacts` lists
`gs104/sip:slsr8m4i@106.222.227.209:18244`. The old gs103 bookmark tab is
gone (contact list has only Cloak020 + gs104) — no more max_contacts fight.
A `wp_hangup.gif` (11:28:57) + `reg_status_blink.gif` (11:29:07) followed —
a call/hangup and a re-register cycle.

**Campaign login capacity — there is NO cap:**

- Campaign 9001 "Manual Dial": `active=Y`, **`max_logged_in_agents=0`
  (= unlimited)**. This ViciCRM build has no `max_linear_searchers`/
  `group_id` columns; limits live in `max_logged_in_agents`.
- `vicidial_campaign_agents`: users 1001–1014 ALL linked to campaign 9001.
- `vicidial_users`: 1001–1014 all `active=Y`, user_level 1, group `Agent`
  (`allowed_campaigns=-ALL-CAMPAIGNS-`), no `agent_ip_list`/`api_ip_list`
  whitelists (both groups empty).

**Actual gaps found (what can look like "can't all log in"):**

1. **1001 and 1002 have EMPTY `phone_login`/`phone_pass`** — no phone row
   match → no ViciPhone panel (and a degraded agent screen). Legacy phones
   `gs102` (pass `test`, no template, is_webphone=N) and `callin` are linked
   to no one.
2. **Only 14 agent users exist** (1001–1014) + admin 6666 — a "15th agent"
   user does not exist.
3. **One browser = one PHP session**: vicidial.php's session cookie is shared
   across tabs of the same browser, so logging in agent B overwrites agent A's
   session. Simultaneous agents need separate browsers/machines/profiles
   (note: incognito windows share cookies with EACH OTHER).
4. **Unique phones are fine**: no duplicate phone_login across users (checked
   via GROUP BY … HAVING count>1 → empty), and each AOR's max_contacts=1 is
   only a conflict risk if two users ever share one phone_login.
---

### diag211–220 (15 Dec afternoon) — "only 1004 can log in" SOLVED: stage-2 phone-credential error, NOT a capacity cap

**Symptom (user):** only agent 1004 gets logged into campaign 9001; the
others can't log in while 1004 is logged in.

**Code walk (diag211–215):**
- vicidial.php login is **two POSTs**. POST#1 carries `VD_login/VD_pass/
  VD_campaign`; if `phone_login`/`phone_pass` are <2 chars it renders the
  "Phone Login" form and exits (~line 1780). POST#2 carries the phone
  credentials → `user_authorization()` (agc/functions.php) → phone-auth
  query (~4447):
  `SELECT count(*) FROM phones,servers WHERE login=.. AND pass=.. AND phones.active='Y' AND phones.server_ip=servers.server_ip AND servers.active_agent_login_server='Y'`
  — 0 rows ⇒ **"Sorry, your phone login and password are not active in
  this system, please try again"** error page + exit.
- `$auth_message` catalogue: LOCK, ERRNETWORK, ERRSERVERS, ERRPHONES,
  ERRDUPLICATE, ERRAGENTS, ERRCAMPAGENTS, ERCASE, IPBLOCK. But:
  - the ERRCAMPAGENTS block is gated by `system_settings.max_logged_in_agents > 0`
    — it is **0**, so the check NEVER runs;
  - ERRPHONES' assignment is **commented out** (functions.php:257);
  - ERRDUPLICATE has no assignment anywhere in functions.php (dead message);
  - `login_kickall=0`.
- The `phones_auto` load-balancing block only runs when `phone_login`
  contains a comma (multi-phone pool) — not our case.

**No-cap proof (diag212, 216, 220):**
- `vicidial_campaigns.max_logged_in_agents=0`, `system_settings.
  max_logged_in_agents=0`, `login_kickall=0`,
  `servers.active='Y'` + `active_agent_login_server='Y'`.
- curl two-stage login of **1005** (gs105/Vici105) at 13:25:03 **while
  1004 was logged in** → **979,556-byte full agent screen** incl. the
  ViciPhone panel; session + live_agents rows created. Same for **1003**.
- `vicidial_live_agents` held **1003 + 1004 + 1006 simultaneously**.
- `vicidial_user_log` 15 Dec: 1003 (08:56), 1006 (08:52/09:04/09:10),
  1004 (09:35/11:26) — all successful LOGINs into campaign 9001.

**Failure pattern in access_log (diag218–220):**
- Two client machines: **139.5.240.68** (Windows Chrome 159) and
  **106.222.227.209** (Mac Chrome 158 — the box running the 1004/1006 tabs).
- Windows 12:47–13:20 and Mac 13:16–13:23: every attempt is
  `GET 2325 → POST 2423 → POST 2440/2439`, then back to `GET 2325`.
  **Not one screen-sized response all day.**
- Access_log sizes are **gzip'd**: `curl --compressed` fresh GET =
  **2316 B** ≈ 2325; raw phone form 6335 B (≈2423 gz); raw error page
  6804 B (≈2440 gz); raw screen 979,556 B (≈151–166 K gz).
- Repro (diag219): stage-2 with `phone_pass=agent1005` (wrong) → 6804 B
  **"Phone Login Error … not active in this system"**; stage-2 with
  `Vici105` → full screen. **Exact match with the browser failures.**
- Failed attempts write NO `vicidial_user_log` row (they die before the
  session insert) — only successes ever appear there.

**Verdict:** the server accepts unlimited concurrent agents. Every failing
attempt died at **stage 2 (phone credentials)** with the "phone login and
password are not active" error — the second form was fed credentials that
don't match `phones.login/pass` (most likely the agent password `agent100X`
or the user id `100X` typed into the phone-login fields).

**Credential cheat-sheet (second form):**

| Agent user | Pass (form 1)   | Phone Login (form 2) | Phone Pass (form 2) |
|------------|-----------------|----------------------|---------------------|
| 1003       | agent1003       | gs103                | Vici103             |
| 1004       | agent1004       | gs104                | Vici104             |
| 1005       | agent1005       | gs105                | Vici105             |
| …          | …               | gs10X                | Vici10X (up to gs114/Vici114) |
| 1001/1002  | agent1001/2     | *(no phone yet — gs102 'test' is unassigned, is_webphone=N)* | |

**Cleanup (diag220):** zombie test sessions 1003/1005 removed from
`vicidial_session_data` + `vicidial_live_agents`; only the real 1004 and
1006 tabs remain.

**One-browser multi-tab note:** each agent tab's JS posts its own
`session_name` (conf_exten_check/logout queries carry it as a POST field),
so several tabs can stay logged in inside ONE browser (this morning's Mac
ran 1004+1006 tabs side by side, polling conf_exten_check every second at
13:26) — but any NEW page load in that browser uses the last login's
cookie. Separate browser profiles/machines remain the clean setup.