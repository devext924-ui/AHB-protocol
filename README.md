# AHB-Lite Protocol — Master, Slave & Verification
 
A compact, synthesizable implementation of the ARM **AMBA AHB-Lite** bus protocol in Verilog: a command-driven master, a memory-mapped slave, and a self-checking testbench that dumps a VCD waveform for EPWave.
 
## Overview
 
- **Single-file design** (`ahb_design.v`) containing the master, slave, and a top-level interconnect.
- **Two-phase pipelined transfers** — address phase followed by data phase, per the AHB specification.
- **Single-beat reads and writes** (`HTRANS = NONSEQ`, `HBURST = SINGLE`, 32-bit `HSIZE`).
- **Wait-state support** through `HREADY` (the master holds until the slave is ready).
- **Error response** — out-of-range addresses return `HRESP = ERROR` (`OKAY`/`ERROR`, as in AHB-Lite).
- **Self-checking testbench** (`ahb_tb.v`) with reusable `ahb_write` / `ahb_read` tasks and a VCD dump for waveform viewing.
## Repository structure
 
```
.
├── ahb_design.v     # ahb_master + ahb_slave + ahb_top (RTL)
├── ahb_tb.v         # Testbench with VCD/EPWave dump
└── README.md
```
 
### Modules
 
| Module       | Role                                                               |
|--------------|-------------------------------------------------------------------|
| `ahb_master` | Command-driven master. Two-state FSM (address → data), honours `HREADY`. |
| `ahb_slave`  | 256 × 32-bit memory slave. `OKAY` for mapped range, `ERROR` out of range. |
| `ahb_top`    | Wires one master to one slave (single-slave interconnect).        |
 
## AHB signals used
 
**Master → Slave:** `HADDR`, `HTRANS`, `HWRITE`, `HSIZE`, `HBURST`, `HWDATA`
**Slave → Master:** `HRDATA`, `HREADY` (`HREADYOUT`), `HRESP`
**Decode:** `HSEL` (tied active — single slave)
 
## Running the simulation
 
### EDA Playground
 
1. Paste `ahb_design.v` into the **Design** pane and `ahb_tb.v` into the **Testbench** pane.
2. Select a Verilog simulator (**Icarus Verilog** or **Aldec Riviera-PRO**).
3. Tick **"Open EPWave after run"**.
4. Click **Run** — `dump.vcd` opens automatically in the waveform viewer.
### Local (Icarus Verilog)
 
```bash
iverilog -o ahb_sim ahb_design.v ahb_tb.v
vvp ahb_sim
# dump.vcd is produced; view with: gtkwave dump.vcd
```
 
## Expected output
 
```
WRITE 0x00000000 = 0xdeadbeef  err=0
WRITE 0x00000004 = 0x12345678  err=0
WRITE 0x00000010 = 0xcafef00d  err=0
READ  0x00000000 = 0xdeadbeef  err=0
READ  0x00000004 = 0x12345678  err=0
READ  0x00000010 = 0xcafef00d  err=0
WRITE 0x00000020 = 0xa5a5a5a5  err=0
WRITE 0x00000024 = 0x5a5a5a5a  err=0
READ  0x00000020 = 0xa5a5a5a5  err=0
READ  0x00000024 = 0x5a5a5a5a  err=0
READ  0xffffff00 = 0x00000000  err=1   <-- out-of-range ERROR
Simulation complete.
```
 
All read-back values match their writes, and the out-of-range access correctly asserts `ERROR`.
 
## Scope & simplifications
 
This is an **AHB-Lite** subset intended for learning and verification:
 
- Single master, single slave — no **arbiter** (multi-master arbitration) or address **decoder** for multiple slaves.
- `HRESP` is 1-bit (`OKAY`/`ERROR`); full AHB's `SPLIT`/`RETRY` responses are not implemented.
- Zero-wait-state slave; the master's wait-state handling is exercised via `HREADY` but the demo slave never stalls.
- Fixed 32-bit word transfers; sub-word `HSIZE` and bursts (`INCR`/`WRAP`) are not modeled.
## License
 
Released under the MIT License.
