import hashlib

def digest(passwd, nonce, cnonce):
    ha1 = hashlib.md5(('gs103:Asterisk:' + passwd).encode()).hexdigest()
    ha2 = hashlib.md5(b'REGISTER:sip:78.17.72.209').hexdigest()
    return hashlib.md5(('%s:%s:%s:%s:%s:%s' % (ha1, nonce, '00000001', cnonce, 'auth', ha2)).encode()).hexdigest()

cases = [
    ('R1 08:43:10', '1797324189/658b9b04a71234d5d316def046a4097c', '00jjmtj0vntd', '6f949c461966829d26a80da5d54036a9'),
    ('R2 08:43:17', '1797324196/05c4d4889fd099964845de3747f8a6e3', 'cp2lkdi6lb0k', 'de8c8b6761982b9025bd5da0255e85f0'),
]
cands = ['Vici103', 'Vici103!', 'vici103', 'Vici103 ', 'Vici103%21', 'Vici103\n']
for label, nonce, cnonce, expect in cases:
    print(label, 'expected', expect)
    for c in cands:
        r = digest(c, nonce, cnonce)
        print('   ', repr(c), '->', r, 'MATCH' if r == expect else '')
print('DONE_BF')