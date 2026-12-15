import base64, re, hashlib, io, sys

raw = open('diag188.txt', 'rb').read().decode('utf-8', 'replace')

def grab(start, end):
    m = re.search(re.escape(start) + r'\s*\n(.*?)\n' + re.escape(end), raw, re.S)
    if not m:
        print('MISSING', start)
        return None
    b = ''.join(m.group(1).split())
    return base64.b64decode(b)

vp = grab('===B64VPINTERP===', '===B64VICIPHONE===')
vi = grab('===B64VICIPHONE===', '===DONE188===')

for name, data in [('vp_interpreter_20261215.php', vp), ('viciphone_20261215.php', vi)]:
    if data is None:
        continue
    open(name, 'wb').write(data)
    print(name, len(data), hashlib.md5(data).hexdigest())
print('DONE_PULL188')