# Small BRAM-backed 5x7 bitmap font for the digits 0-9, used by
# digit_display to render the head-angle readout. Each digit is 7 rows of
# 5 pixels; each line of the .mem file is one row, 5 bits, MSB = leftmost
# column. Address into the BRAM is `digit*7 + row`.
FONT = {
    0: [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
    1: ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
    2: [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
    3: [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."],
    4: ["#...#", "#...#", "#...#", "#####", "....#", "....#", "....#"],
    5: ["#####", "#....", "#....", "####.", "....#", "#...#", ".###."],
    6: [".###.", "#....", "#....", "####.", "#...#", "#...#", ".###."],
    7: ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
    8: [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
    9: [".###.", "#...#", "#...#", ".####", "....#", "....#", ".###."],
}

with open("../data/font.mem", "w") as f:
    for digit in range(10):
        for row in FONT[digit]:
            bits = 0
            for col, ch in enumerate(row):
                if ch == "#":
                    bits |= 1 << (4 - col)  # column 0 = leftmost = MSB
            f.write(format(bits, "02x") + "\n")
