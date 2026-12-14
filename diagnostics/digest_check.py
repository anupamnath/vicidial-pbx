import hashlib

# From the captured REGISTER at 16:15:38 (diag155)
username = 'gs103'
realm    = 'Asterisk'
nonce    = '1797264938/381f26d4d9f1f7751f714c75ed423ddd'
uri      = 'sip:78.17.72.209'
qop      = 'auth'
cnonce   = '8o3hr93ibhpu'
nc       = '00000001'
method   = 'REGISTER'
sent     = '7391163143371ade2a0109498df2d43a'

ha2 = hashlib.md5(('%s:%s' % (method, uri)).encode()).hexdigest()

for pw in ['Vici103', 'Vici103!', 'Vici103%21', 'vici103']:
    ha1 = hashlib.md5(('%s:%s:%s' % (username, realm, pw)).encode()).hexdigest()
    resp = hashlib.md5(('%s:%s:%s:%s:%s:%s' % (ha1, nonce, nc, cnonce, qop, ha2)).encode()).hexdigest()
    mark = '  <=== MATCH: phone used this password' if resp == sent else ''
    print('%-12s -> %s%s' % (pw, resp, mark))

print('phone sent:      ', sent)