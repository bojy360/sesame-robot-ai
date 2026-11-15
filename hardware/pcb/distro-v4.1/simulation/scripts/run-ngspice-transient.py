import ctypes as c,json,sys,time
lib='/Applications/KiCad/KiCad.app/Contents/Frameworks/libngspice.0.dylib';logs=[]
SEND=c.CFUNCTYPE(c.c_int,c.c_char_p,c.c_int,c.c_void_p)(lambda s,i,u:logs.append(s.decode(errors='replace')) or 0)
STAT=c.CFUNCTYPE(c.c_int,c.c_char_p,c.c_int,c.c_void_p)(lambda s,i,u:0)
EXIT=c.CFUNCTYPE(c.c_int,c.c_int,c.c_bool,c.c_bool,c.c_int,c.c_void_p)(lambda a,b,d,i,u:0)
class V(c.Structure):_fields_=[('name',c.c_char_p),('type',c.c_int),('flags',c.c_short),('real',c.POINTER(c.c_double)),('comp',c.c_void_p),('length',c.c_int)]
n=c.CDLL(lib);n.ngSpice_Init(SEND,STAT,EXIT,None,None,None,None);n.ngSpice_Command.argtypes=[c.c_char_p];n.ngSpice_Circ.argtypes=[c.POINTER(c.c_char_p)];n.ngSpice_CurPlot.restype=c.c_char_p;n.ngGet_Vec_Info.argtypes=[c.c_char_p];n.ngGet_Vec_Info.restype=c.POINTER(V)
n.ngSpice_Command(b'codemodel /Applications/KiCad/KiCad.app/Contents/PlugIns/sim/ngspice/analog.cm');n.ngSpice_Command(b'codemodel /Applications/KiCad/KiCad.app/Contents/PlugIns/sim/ngspice/spice2poly.cm');[n.ngSpice_Command(('codemodel /Applications/KiCad/KiCad.app/Contents/PlugIns/sim/ngspice/'+f+'.cm').encode()) for f in ['xtradev','xtraevt','digital','tlines','table']];n.ngSpice_Command(b'set ngbehavior=psa');lines=[x.encode() for x in open(sys.argv[1]).read().splitlines()];arr=(c.c_char_p*(len(lines)+1))(*lines,None);rc=n.ngSpice_Circ(arr);print('loaded',rc,logs[-8:],flush=True);rc2=n.ngSpice_Command(b'run') if rc==0 else -1;plot=n.ngSpice_CurPlot();vec={}
for name in sys.argv[3:]:
 v=n.ngGet_Vec_Info(plot+b'.'+name.encode()) if plot else None
 if v and v.contents.real:vec[name]=[v.contents.real[i] for i in range(v.contents.length)]
import gzip
json.dump({'rc':rc,'run':rc2,'plot':plot.decode() if plot else '', 'vectors':vec,'log':logs[-150:]},(gzip.open(sys.argv[2],'wt') if sys.argv[2].endswith('.gz') else open(sys.argv[2],'w')));print('done',rc2,{k:len(v) for k,v in vec.items()},logs[-8:],flush=True)
