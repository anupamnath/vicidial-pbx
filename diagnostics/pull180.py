import base64, difflib, os, hashlib

d = os.path.dirname(os.path.abspath(__file__))
lines = open(os.path.join(d, 'diag180.txt'), 'r', encoding='utf-8', errors='replace').read().splitlines()

def section(start, end):
    i = lines.index(start); j = lines.index(end)
    return ''.join(l.strip() for l in lines[i+1:j] if l.strip() and not l.startswith('='))

js_b64 = section('===B64JS===', '===B64TPL===')
tpl_b64 = section('===B64TPL===', '===SIZES===')

js = base64.b64decode(js_b64)
tpl = base64.b64decode(tpl_b64)

out_js = os.path.join(d, 'vici_phone_20261214c.js')
out_tpl = os.path.join(d, 'vp_template_20261214c.php')
open(out_js, 'wb').write(js)
open(out_tpl, 'wb').write(tpl)

print('js bytes:', len(js), 'md5:', hashlib.md5(js).hexdigest())
print('tpl bytes:', len(tpl), 'md5:', hashlib.md5(tpl).hexdigest())
print('markers in js:', js.count(b'VP-MOVE-DONE'), js.count(b'CLI loaded'), js.count(b'mySession.invite(inviteOptions)'))
print('cache-buster in tpl:', b'20261214c' in tpl)

# diff against last known served capture
old = open(os.path.join(d, 'vp_served2.js'), 'rb').read()
diff = difflib.unified_diff(
    old.decode('utf-8', 'replace').splitlines(),
    js.decode('utf-8', 'replace').splitlines(),
    fromfile='a/vici_phone.js (served pre-fix, vp_served2.js)',
    tofile='b/vici_phone.js (v=20261214c, CLI fix)', lineterm='')
ddiff = '\n'.join(diff) + '\n'
open(os.path.join(d, 'vici_phone_cli_fix.diff'), 'w', encoding='utf-8', newline='\n').write(ddiff)
print('diff lines:', ddiff.count('\n'))
print('DONE_PULL')