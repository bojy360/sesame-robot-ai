
import sys, json, ctypes as ct
lib, cir, out = sys.argv[1], sys.argv[2], sys.argv[3]
mode = sys.argv[4] if len(sys.argv) > 4 else "op"
LOG = []
logfile = open(out + '.live.log', 'w', buffering=1)
def log(s):
    t=s.decode(errors='replace'); LOG.append(t); logfile.write(t+'\n'); return 0
SEND = ct.CFUNCTYPE(ct.c_int, ct.c_char_p, ct.c_int, ct.c_void_p)(lambda s, i, u: log(s))
STAT = ct.CFUNCTYPE(ct.c_int, ct.c_char_p, ct.c_int, ct.c_void_p)(lambda s, i, u: 0)
EXIT = ct.CFUNCTYPE(ct.c_int, ct.c_int, ct.c_bool, ct.c_bool, ct.c_int, ct.c_void_p)(lambda a, b, c, i, u: 0)
class VecInfo(ct.Structure):
    _fields_ = [('vname', ct.c_char_p), ('vtype', ct.c_int), ('vflags', ct.c_short),
                ('vrealdata', ct.POINTER(ct.c_double)), ('vcompdata', ct.c_void_p), ('vlength', ct.c_int)]
ng = ct.CDLL(lib)
ng.ngSpice_Init(SEND, STAT, EXIT, None, None, None, None)
if mode == 'tran':
    import os
    base = os.path.join(os.path.dirname(lib), 'ngspice')
    if not os.path.isdir(base): base = os.path.join(os.path.dirname(os.path.dirname(lib)), 'PlugIns/sim/ngspice')
    for module in ['analog', 'spice2poly', 'xtradev', 'xtraevt', 'digital', 'tlines', 'table']:
        path = os.path.join(base, module + '.cm')
        if os.path.exists(path): ng.ngSpice_Command(('codemodel ' + path).encode())
    ng.ngSpice_Command(b'set ngbehavior=psa')
ng.ngSpice_Circ.argtypes = [ct.POINTER(ct.c_char_p)]
ng.ngSpice_Command.argtypes = [ct.c_char_p]
ng.ngSpice_CurPlot.restype = ct.c_char_p
ng.ngSpice_AllVecs.argtypes = [ct.c_char_p]
ng.ngSpice_AllVecs.restype = ct.POINTER(ct.c_char_p)
ng.ngGet_Vec_Info.argtypes = [ct.c_char_p]
ng.ngGet_Vec_Info.restype = ct.POINTER(VecInfo)
lines = [l.encode() for l in open(cir, encoding='utf-8').read().split('\n')]
arr = (ct.c_char_p * (len(lines) + 1))(*lines, None)
rc = ng.ngSpice_Circ(arr)
ng.ngSpice_Command(b'set klu')
rc2 = ng.ngSpice_Command(b'run') if rc == 0 else -1
plot = ng.ngSpice_CurPlot()
vecs = {}
if plot and plot.startswith(mode.encode()):
    names = ng.ngSpice_AllVecs(plot)
    i = 0
    while names[i]:
        name = names[i]
        info = ng.ngGet_Vec_Info(plot + b'.' + name)
        if info and info.contents.vlength > 0 and info.contents.vrealdata:
            if mode == 'op': vecs[name.decode().lower()] = info.contents.vrealdata[0]
            elif info.contents.vlength <= 2000000:
                vecs[name.decode().lower()] = [info.contents.vrealdata[k] for k in range(info.contents.vlength)]
        i += 1
json.dump(dict(ok=bool(vecs) and rc == 0 and rc2 == 0, rc=rc, run=rc2, vectors=vecs, log=LOG[-60:]), open(out, 'w'))
