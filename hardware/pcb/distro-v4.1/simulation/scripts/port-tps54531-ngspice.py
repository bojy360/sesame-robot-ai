from pathlib import Path
import re,math,json
root=Path(__file__).resolve().parents[1];lib=(root/'vendor/TPS54531_TRANS.LIB').read_text();mods={}
def num(s):
 s=s.lower().removesuffix('v');m=re.fullmatch(r'([0-9.e+-]+)([a-z]*)',s);return float(m[1])*{'':1,'m':1e-3,'u':1e-6,'n':1e-9,'k':1e3,'meg':1e6,'g':1e9}[m[2]]
for m in re.finditer(r'^\.MODEL\s+(\S+)\s+VSWITCH\s+([^\n]+)',lib,re.M|re.I):mods[m[1]]= {k.lower():num(v) for k,v in re.findall(r'(\w+)\s*=\s*(\S+)',m[2])}
for name,p in mods.items():
 u=f'min(max((v(1,2)-({p["voff"]}))/{p["von"]-p["voff"]},0),1)';expr=f'v(3,4)/({p["roff"]}*({p["ron"]/p["roff"]:.15g})^(({u})^2*(3-2*({u}))))'
 lib=re.sub(r'^S_(\S+)\s+3 4 1 2 '+re.escape(name)+r'\s*$',lambda m:'B_'+m[1]+' 3 4 I='+expr,lib,flags=re.M)
 lib=re.sub(r'^\.MODEL\s+'+re.escape(name)+r'\s+VSWITCH[^\n]+','* Port: Cadence continuous cubic log-resistance '+name,lib,flags=re.M|re.I)
# Keep current-replica sensing for the controller, but supply these bookkeeping
# branches from an ideal VIN copy. VIN itself already carries the physical switch current.
lib=lib.replace('G_U42_ABMI4         VIN N31318','E_VIN_SENSE VIN_SENSE GND VIN GND 1\nG_U42_ABMI4         VIN_SENSE N31318')
lib=lib.replace('X_U42_F2    VIN U42_N00618 VIN U42_N00718','X_U42_F2    VIN U42_N00618 VIN_SENSE U42_N00718')

# Documented BOOT-PH UVLO must participate in PWM permission.
lib=lib.replace('X_U46         N31330 ECO N36745 N31368 AND3_BASIC','X_U46         N31330 ECO N36930 N31368 AND3_BASIC')
# Exact unity-gain isolation: the original CCVS voltage does not depend on
# its output loading, and no other element reads that output branch current.
lib=lib.replace('C_U41_C38         OC U41_N03360  1u','E_OC_BUFFER OC_FILTER GND OC GND 1\nC_U41_C38         OC_FILTER U41_N03360  1u')
out=root/'vendor/TPS54531_NGSPICE_COMPAT.LIB'
out.write_text(lib)
print(out)
