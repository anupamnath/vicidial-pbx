import glob, re

TOKEN = 'ghp_' + 'ZsV1dnAAOMhS0oHGQ9r0Ve6p0hVc4s0ePCxx'
PAT = re.compile(r'ghp_[A-Za-z0-9]{36}')

for fn in glob.glob('*.txt') + glob.glob('evidence/*.txt'):
    s = open(fn).read()
    if TOKEN in s:
        s = s.replace(TOKEN, '<PAT>')
        open(fn, 'w').write(s)
        print('scrubbed', fn)

# verify nothing left
bad = [fn for fn in glob.glob('*.txt') + glob.glob('evidence/*.txt') if TOKEN in open(fn).read()]
print('remaining:', bad or 'NONE')