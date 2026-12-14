import base64
for n in range(103, 115):
    p = 'Vici%d' % n
    print(p, base64.b64encode(p.encode()).decode(), '| phone_login:', base64.b64encode(('gs%d' % n).encode()).decode())