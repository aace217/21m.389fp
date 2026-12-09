"""
PYNQ AXI IIC sensor test + EMIO GPIO_O output (run on the PYNQ-Z2, e.g. paste into a notebook cell).

Same as pynq_iic_sensor_test.py, but every loop iteration it also drives the
raw X-axis readings onto the PS EMIO GPIO_O pins (via pynq.GPIO):

    GPIO_O[15:0]   = gyro  X  (raw signed 16-bit counts, two's complement)
    GPIO_O[31:16]  = accel X  (raw signed 16-bit counts, two's complement)
    GPIO_O[63:32]  = unused (not opened by this script)

Talks to the L3GD20H gyro + LSM303DLHC accel/mag over an AXI IIC IP in the PL:
  1. prints AXI IIC bus status
  2. probes each sensor's ID register (a correct ID proves reads really work)
  3. configures gyro + accel with the same settings as hdl/accelerometer_talker.sv
  4. streams X/Y/Z from both, and outputs the X values on GPIO_O

Expected when working:
  SR = 0xC0 when idle, gyro WHO_AM_I = 0xD7 (0xD4 on L3GD20),
  accel CTRL1_A = 0x07 before config / 0x57 after, mag IRA_REG_M = 0x48,
  board flat and still: accel z ~ +1 g, x/y ~ 0; gyro ~ 0 dps.

PYNQ's AxiIIC (pynq/lib/iic.py) calls the Xilinx C driver through cffi:
buffers must be cffi `unsigned char[]`, and option=AxiIIC.REPEAT_START (1)
keeps the bus for a repeated START. A probe of an address with no device
fails with "Could not send I2C data"; the core is then reset so the bus is
released for the next probe.
"""
import time, struct
from pynq import Overlay, MMIO, GPIO
from pynq.lib.iic import AxiIIC

ol   = Overlay("design_1.bit")                      # <-- your bitstream (with matching .hwh)
iic  = AxiIIC(ol.ip_dict["axi_iic_0"])
regs = MMIO(ol.ip_dict["axi_iic_0"]["phys_addr"], 0x200)   # raw AXI IIC registers

# ---- GPIO_O (PS EMIO) output ----------------------------------------------
# pynq.GPIO exposes one sysfs pin per bit. get_gpio_pin(n) maps EMIO bit n
# (GPIO_O[n]) to the Linux pin number.
GPIO_BITS = 32                                      # gyro[15:0] + accel[31:16]
gpio_pins = [GPIO(GPIO.get_gpio_pin(i), "out") for i in range(GPIO_BITS)]
_last_word = None

def gpio_write(word):
    """Drive GPIO_O[31:0] with `word`; only touches pins whose bit changed."""
    global _last_word
    for i, pin in enumerate(gpio_pins):
        bit = (word >> i) & 1
        if _last_word is None or bit != (_last_word >> i) & 1:
            pin.write(bit)
    _last_word = word

def pack(gyro_x, accel_x):
    """gyro X -> bits [15:0], accel X -> bits [31:16] (both signed 16-bit)."""
    return ((accel_x & 0xFFFF) << 16) | (gyro_x & 0xFFFF)

SR, ISR = 0x104, 0x020
def bus_status():
    sr, isr = regs.read(SR), regs.read(ISR)
    print(f"SR=0x{sr:02X} (idle bus should be 0xC0, bus_busy={sr>>2 & 1})  ISR=0x{isr:02X}")

def clear_isr():                 # ISR bits are toggle-on-write: write back what's set
    regs.write(ISR, regs.read(ISR))

def nacked():                    # ISR bit 1: no ACK received (address or data)
    return bool(regs.read(ISR) & 0x02)

def recover():
    """Reset the AXI IIC core. Needed if a transaction dies half-way: after a
    send with REPEAT_START the core keeps holding the bus, and every later
    send fails with 'Could not send I2C data' until it is reset."""
    regs.write(0x040, 0xA)       # SOFTR: soft reset key
    regs.write(0x100, 0x01)      # CR: re-enable the core
    clear_isr()

# ---- register helpers (7-bit addresses!) --------------------------------
# PYNQ's AxiIIC passes buffers straight to C as `unsigned char *`, so they must
# be cffi buffers, not bytes/bytearray.
ffi = AxiIIC._ffi

def write_reg(addr, reg, val):
    iic.send(addr, ffi.new("unsigned char[]", [reg, val]), 2)   # ST, SAD+W, SUB, DATA, SP

def read_regs(addr, reg, n=1, autoinc_bit=True):
    sub = reg | 0x80 if (n > 1 and autoinc_bit) else reg    # MSB of SUB = auto-increment
    iic.send(addr, ffi.new("unsigned char[]", [sub]), 1,
             option=AxiIIC.REPEAT_START)                    # keep the bus: repeated START next
    buf = ffi.new("unsigned char[]", n)
    iic.receive(addr, buf, n)                               # SR, SAD+R, DATA..., NMAK, SP
    return bytes(ffi.buffer(buf, n))

def probe(name, addr, reg, expected):
    clear_isr()
    try:
        val = read_regs(addr, reg)[0]
    except Exception as e:
        print(f"  {name:22s} @0x{addr:02X}: no response ({e})")
        recover()                # release the bus so the next probe can run
        return False
    if nacked():
        print(f"  {name:22s} @0x{addr:02X}: no ACK (nothing at this address)")
        return False
    ok = val in expected
    print(f"  {name:22s} @0x{addr:02X}: reg 0x{reg:02X} = 0x{val:02X} "
          f"{'OK' if ok else 'UNEXPECTED, expected ' + '/'.join(hex(e) for e in expected)}")
    return ok

# ---- 1. bus health -------------------------------------------------------
print("Bus status:")
bus_status()

# ---- 2. identify devices -------------------------------------------------
print("\nProbing:")
gyro_addr = None
for a in (0x6B, 0x6A):                                       # SA0 high / low
    if probe("L3GD20H WHO_AM_I", a, 0x0F, (0xD7, 0xD4)):
        gyro_addr = a
        break
accel_ok = probe("LSM303 accel CTRL1_A", 0x19, 0x20, (0x07,))  # no WHO_AM_I; reset value 0x07
mag_ok   = probe("LSM303 mag IRA_REG_M", 0x1E, 0x0A, (0x48,))  # ID register = 'H'

# ---- 3. configure + stream (same settings as accelerometer_talker.sv) ----
if gyro_addr is not None:
    write_reg(gyro_addr, 0x23, 0x80)   # CTRL4: BDU=1, little-endian, +/-245 dps
    write_reg(gyro_addr, 0x20, 0x0F)   # CTRL1: 100 Hz, PD=1, X/Y/Z on
    print(f"\ngyro CTRL1 readback = 0x{read_regs(gyro_addr, 0x20)[0]:02X} (expect 0x0F)")
if accel_ok:
    write_reg(0x19, 0x23, 0x80)        # CTRL_REG4_A: BDU=1, little-endian, +/-2 g
    write_reg(0x19, 0x20, 0x57)        # CTRL_REG1_A: 100 Hz, normal mode, X/Y/Z on
    print(f"accel CTRL1_A readback = 0x{read_regs(0x19, 0x20)[0]:02X} (expect 0x57)")

time.sleep(0.05)                       # let the first samples convert

print("\nStreaming (Ctrl-C / interrupt the kernel to stop):")
print("GPIO_O[15:0] = gyro X raw, GPIO_O[31:16] = accel X raw")
gx_raw = ax_raw = 0                    # a missing sensor outputs 0
try:
    while True:
        line = ""
        if gyro_addr is not None:
            gx_raw, gy, gz = struct.unpack("<hhh", read_regs(gyro_addr, 0x28, 6))
            line += f"gyro dps  x={gx_raw*0.00875:+8.2f} y={gy*0.00875:+8.2f} z={gz*0.00875:+8.2f}   "
        if accel_ok:
            ax_raw, ay, az = struct.unpack("<hhh", read_regs(0x19, 0x28, 6))
            line += f"accel g  x={(ax_raw>>4)*0.001:+6.3f} y={(ay>>4)*0.001:+6.3f} z={(az>>4)*0.001:+6.3f}"
        word = pack(gx_raw, ax_raw)
        gpio_write(word)
        print(f"{line}  GPIO_O=0x{word:08X}", end="\r")
        time.sleep(0.1)
except KeyboardInterrupt:
    print()
finally:
    for pin in gpio_pins:              # unexport the sysfs pins
        pin.release()
