from numpy import fromfile

COEFFS_PER_LINE = 4

def write_coeffs(f, values):
    # Each line is one COEFF_WIDTH*COEFFS_PER_LINE-wide BRAM word. The first
    # coefficient of the group must land in the word's least-significant
    # bits (since that's decoded as index 0 on the way back out), so each
    # group is written in reverse order.
    for start in range(0, len(values), COEFFS_PER_LINE):
        group = values[start:start + COEFFS_PER_LINE]
        for v in reversed(group):
            f.write(format(int(v) & 0xFFFF, '04x'))
        f.write("\n")

with open("../data/hrtf_l.mem", "w") as fl, open("../data/hrtf_r.mem", "w") as fr:
    # 0-180
    for a in range(0, 180, 5):
        # Load appropriate response
        h = fromfile( 'elev0/H0e%.3da.dat' % (a), dtype='>i2').astype('int64')
        hrtf_l = h[::2]
        hrtf_r = h[1::2]

        # iterate through hrtfs and write them
        write_coeffs(fl, hrtf_l[:128])
        write_coeffs(fr, hrtf_r[:128])

    # 180 - 360: mirror of the front hemisphere across the symmetry plane,
    # with L/R swapped. The correct mirror of target angle (180+a) is
    # (360 - (180+a)) = (180-a), not a itself. There's no measured 180 file,
    # so the a=0 case (target angle exactly 180) falls back to the nearest
    # measured angle, 175.
    for a in range(0, 180, 5):
        mirror_a = 180 - a
        if mirror_a == 180:
            mirror_a = 175
        h = fromfile( 'elev0/H0e%.3da.dat' % (mirror_a), dtype='>i2').astype('int64')
        hrtf_l = h[1::2]
        hrtf_r = h[::2]

        write_coeffs(fl, hrtf_l[:128])
        write_coeffs(fr, hrtf_r[:128])
