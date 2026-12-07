import math

# Coarse cos/sin lookup table for draw_circle's angle-to-screen-position
# math. One degree of resolution (0-359), 8-bit signed fixed point per
# value (Q7: +/-127 represents +/-1.0 -- plenty of precision for a HUD
# this size). Each line is one 16-bit BRAM word: cos in the upper byte,
# sin in the lower byte.
SCALE = 127
NUM_ANGLES = 360

with open("../data/trig.mem", "w") as f:
    for angle in range(NUM_ANGLES):
        rad = math.radians(angle)
        cos_v = max(-128, min(127, round(SCALE * math.cos(rad))))
        sin_v = max(-128, min(127, round(SCALE * math.sin(rad))))
        word = ((cos_v & 0xFF) << 8) | (sin_v & 0xFF)
        f.write(format(word, "04x") + "\n")
