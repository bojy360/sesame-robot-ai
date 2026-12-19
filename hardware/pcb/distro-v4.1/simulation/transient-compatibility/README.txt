Canonical model: ../vendor/TPS54531_NGSPICE_COMPAT.LIB
Each accepted case is also a self-contained .cir file.
Run using ../scripts/run-ngspice-transient.py with KiCad ngspice installed.
Example from project root:
python3 simulation/scripts/run-ngspice-transient.py simulation/transient-compatibility/low.cir /tmp/low-rerun.json.gz time out vin boot ph comp xu.n36930 xu.u42_chk4 lout#branch vbat#branch
A zero solver command return is insufficient: require final time 0.008 s, finite vectors and no aborted log.
Full accepted waves are preserved in raw/ and ignored by Git; plot CSVs are extrema-preserving samples only.
Engineering model limits and source changes are detailed in reports/electrical-compatibility-validation.md.
