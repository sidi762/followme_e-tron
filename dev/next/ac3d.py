"""Read and write AC3D files, keeping object names, groups and materials."""
import numpy as np


class Obj:
    def __init__(self, kind='poly', name=''):
        self.kind, self.name = kind, name
        self.texture, self.texrep, self.texoff = None, None, None
        self.v = np.zeros((0, 3))
        self.surfs = []     # (flags, material, [vertex indices], [(u, v)])
        self.kids = []
        self.loc = np.zeros(3)
        self.rot = None
        self.crease = None


def read(path):
    lines = open(path, encoding='utf-8', errors='surrogateescape').read().split('\n')
    i, mats = 1, []
    while lines[i].startswith('MATERIAL'):
        mats.append(lines[i].rstrip('\r')); i += 1

    def obj(i):
        o = Obj(lines[i].split()[1]); i += 1
        while True:
            t = lines[i].split(None, 1)
            k, a = (t[0] if t else ''), (t[1].strip() if len(t) > 1 else '')
            if k == 'name': o.name = a.strip('"')
            elif k == 'texture': o.texture = a.strip('"')
            elif k == 'loc': o.loc = np.array(a.split(), float)
            elif k == 'rot': o.rot = a
            elif k == 'texrep': o.texrep = a
            elif k == 'texoff': o.texoff = a
            elif k == 'crease': o.crease = float(a)
            elif k == 'data': i += 1
            elif k == 'numvert':
                n = int(a)
                o.v = np.array([lines[i + 1 + j].split()[:3] for j in range(n)], float).reshape(-1, 3); i += n
            elif k == 'numsurf':
                i += 1
                for _ in range(int(a)):
                    flags, mat = int(lines[i].split()[1], 16), 0; i += 1
                    if lines[i].startswith('mat'): mat = int(lines[i].split()[1]); i += 1
                    n = int(lines[i].split()[1]); i += 1
                    refs = [lines[i + j].split() for j in range(n)]; i += n
                    o.surfs.append((flags, mat, [int(r[0]) for r in refs], [(float(r[1]), float(r[2])) for r in refs]))
                continue
            elif k == 'kids':
                i += 1
                for _ in range(int(a)):
                    c, i = obj(i); o.kids.append(c)
                return o, i
            i += 1

    return mats, obj(i)[0]


def walk(o, path=(), offset=np.zeros(3)):
    """Yield every object with the names above it and its offset in the file's axes"""
    offset = offset + o.loc
    yield o, path, offset
    for c in o.kids:
        yield from walk(c, path + (o.name,), offset)


def num(x):
    s = '%.6g' % x
    return '0' if s == '-0' else s


def write(path, mats, root, note=''):
    out = ['AC3Db'] + mats

    def obj(o):
        out.append('OBJECT ' + o.kind)
        if o.name: out.append('name "%s"' % o.name)
        if o.texture: out.append('texture "%s"' % o.texture)
        if o.texrep: out.append('texrep ' + o.texrep)
        if o.texoff: out.append('texoff ' + o.texoff)
        if o.rot: out.append('rot ' + o.rot)
        if np.any(o.loc): out.append('loc ' + ' '.join(map(num, o.loc)))
        if o.crease is not None: out.append('crease %g' % o.crease)
        if len(o.v):
            out.append('numvert %d' % len(o.v))
            out.extend('%.5f %.5f %.5f' % tuple(p) for p in o.v)
            out.append('numsurf %d' % len(o.surfs))
            for flags, mat, idx, uv in o.surfs:
                out.append('SURF 0x%x\nmat %d\nrefs %d' % (flags, mat, len(idx)))
                out.extend('%d %s %s' % (a, num(b[0]), num(b[1])) for a, b in zip(idx, uv))
        out.append('kids %d' % len(o.kids))
        for c in o.kids: obj(c)

    obj(root)
    open(path, 'w', encoding='utf-8', errors='surrogateescape').write('\n'.join(out) + '\n')
