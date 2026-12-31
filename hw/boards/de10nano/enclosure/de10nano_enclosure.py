"""Parametric desk-wedge enclosure: DE10-Nano plus an Elecrow RR050 5" HDMI display.

Run:
  python hw/boards/de10nano/enclosure/de10nano_enclosure.py [out_dir]
which relaunches itself in headless Blender (found via $BLENDER, PATH or the
default install folder), or directly:
  blender --background --factory-startup --python hw/boards/de10nano/enclosure/de10nano_enclosure.py -- [out_dir]

Writes base.stl, face.stl and roof.stl in print orientation, plus
de10nano_enclosure.blend (assembly with rough reference models of the board and
display) and preview PNGs. The default out_dir is build/enclosure.

Shape: a triangular prism lying on its side. The front face leans back
(ALPHA from the desk) and carries the display; a sloped roof runs from the
ridge down to a short back wall that carries the ports.

Parts:
  base  floor, side walls and back wall; standoffs for the DE10-Nano, ledges
        and ridge blocks the panels screw into. Prints upright without supports
        except the two small ridge blocks.
  face  front panel with the screen window, a locating frame and four bosses for
        clamp tabs that hold the display against the window. Prints face down.
  roof  roof panel with vents over the FPGA. Prints face down.

The DE10-Nano lies flat with its long axis front-to-back: Ethernet, UART-USB
and USB-OTG come out of the back wall, and its microSD card out of the right
side wall. HDMI, the DC jack and USB-Blaster face forward inside; HDMI goes to
the display with a short cable (90-degree plug at the display end), and DC and
USB-Blaster reach the back wall through panel-mount extension cables. The
display can take 5 V from its 2x13 header instead of its micro-USB.

Frame: x across the width (left to right seen from the front), y from the
front edge towards the back, z up from the desk. Units are mm. The board's own
coordinates (u along its long edge from the HDMI end, v from the GPIO_0 edge)
follow Terasic's mechanical drawing.

Values marked "approx" come from photos or vendor drawings; check them with
calipers before printing a final version.
"""

import glob
import math
import os
import shutil
import subprocess
import sys

try:
    import bpy
    from mathutils import Matrix, Vector
except ImportError:
    # Plain Python: re-run this script inside headless Blender.
    def find_blender():
        if os.environ.get("BLENDER"):
            return os.environ["BLENDER"]
        found = shutil.which("blender")
        if found:
            return found
        pf = os.environ.get("ProgramFiles", r"C:\Program Files")
        hits = sorted(glob.glob(os.path.join(pf, "Blender Foundation", "Blender*", "blender.exe")))
        return hits[-1] if hits else None

    blender = find_blender()
    if not blender:
        sys.exit("Blender not found; install it, put it on PATH, or set BLENDER to blender.exe")
    cmd = [blender, "--background", "--factory-startup", "--python", os.path.abspath(__file__), "--"] + sys.argv[1:]
    sys.exit(subprocess.call(cmd))

# ---------------------------------------------------------------- DE10-Nano
BOARD_L, BOARD_D, PCB_T = 106.92, 68.59, 1.6
HOLES = [(3.18, 3.18), (103.74, 3.18), (3.18, 65.41), (103.74, 65.41)]
# Parts above the PCB: (name, u0, v0, u1, v1, height), approx
DE10_PARTS = [
    ("hdmi", 0.42, 36.46, 12.0, 51.46, 5.6),
    ("dc_jack", -0.5, 53.47, 13.5, 62.47, 11.0),
    ("usb_blaster", 0.0, 18.86, 9.0, 26.56, 4.0),
    ("ethernet", 86.0, 16.75, 108.5, 32.75, 13.5),
    ("uart_usb", 99.49, 39.56, 108.0, 47.26, 4.0),
    ("usb_otg", 101.96, 53.98, 107.7, 61.48, 3.0),
    ("gpio0", 20.05, 0.89, 70.85, 5.97, 8.5),
    ("gpio1", 20.05, 61.34, 70.85, 66.42, 8.5),
    ("ltc", 77.9, 62.5, 99.0, 67.6, 8.5),
    ("adc", 86.5, 0.9, 99.2, 6.0, 8.5),
    ("fpga", 42.0, 30.0, 65.0, 53.0, 2.5),
    ("slide_switches", 39.3, 11.3, 58.7, 21.6, 6.0),
] + [
    (f"arduino{i}", 3.924 + u, 5.72 + v, 3.924 + u + 2.54 * n, 5.72 + v + 2.54, 8.5)
    for i, (u, v, n) in enumerate([(17.526, 49.53, 10), (44.45, 49.53, 8), (26.67, 1.27, 8), (49.53, 1.27, 6)])
]
# Cables leaving the front (HDMI, DC, USB-Blaster) need this much room
FRONT_PLUG_L, FRONT_PLUG_H, FRONT_PLUG_V = 20.0, 12.0, (15.0, 66.0)
# Back-wall openings: (name, v_lo, v_hi, z_center_above_pcb, open_w, open_h)
BACK_PORTS = [
    ("ethernet", 16.75, 32.75, 6.75, 17.0, 14.3),
    ("uart_usb", 39.56, 47.26, 2.0, 12.0, 8.0),
    ("usb_otg", 53.98, 61.48, 1.5, 12.0, 7.0),
]
BOARD_SD_U = (5.0, 24.0)   # underside microSD, ejects through the v=0 edge, approx

# ---------------------------------------------------------------- display
# Elecrow RR050 (RPA05010R), same board as the LCDwiki MPI5008 drawing. Display
# coordinates are front view from the PCB's lower-left corner; the HDMI
# connector is on the top edge, on the back.
DISP_W, DISP_H = 121.11, 77.93
DISP_T = 7.0               # PCB back to touch-panel front, approx
DISP_VA = (109.2, 66.05)   # viewing area, assumed centred, approx
DISP_BACK_DEPTH = 8.5      # tallest part on the back (2x13 header)
# Parts on the back: (name, x0, y0, x1, y1, depth)
DISP_BACK = [
    ("pi_socket", 42.3, 23.4, 76.4, 29.3, 8.5),
    ("hdmi", 45.45, 67.5, 59.95, 78.4, 6.0),
    ("usb", 70.44, 72.9, 77.69, 78.2, 3.0),
    ("backlight_sw", 113.0, 10.5, 119.0, 21.6, 4.0),
]
DISP_PLUG = (42.0, 63.0, 15.0, 13.0)  # HDMI plug zone: x0, x1, length past top edge, depth

# ---------------------------------------------------------------- enclosure
ALPHA = 60.0               # screen angle from the desk
CHIN = 20.0                # along the face, from the desk edge to the display
FACE_T = 2.5
ROOF_T = 2.5
SIDE_T = 3.0
BACK_T = 2.5
FLOOR = 2.5
BACK_H = 32.0              # back wall height
DISP_CL = 0.4
FRAME_T = 1.6
LIP_W = 6.0                # panel ledges on the side walls
RIDGE_BLOCK = 12.0
PANEL_GAP = 0.2
STANDOFF_H, STANDOFF_R = 6.0, 3.0
PILOT_D, PILOT_DEPTH = 2.6, 6.0          # M3 self-tap into the standoffs
PANEL_HOLE_D, PANEL_PILOT_D = 2.8, 2.1   # M2.5 panel screws
PANEL_CBORE_D, PANEL_CBORE_H = 5.2, 1.0
BOSS_R, BOSS_PILOT_D = 3.5, 2.1          # display clamp-tab bosses
BOARD_CL = 1.0
BACK_PANEL_DC_D = 8.0      # panel-mount 5.5x2.1 barrel jack, approx
BACK_PANEL_USB = (12.0, 7.0, 28.0, 3.2)  # opening w, h, screw pitch, screw d
SEG = 48

# ---------------------------------------------------------------- layout
CA, SA = math.cos(math.radians(ALPHA)), math.sin(math.radians(ALPHA))
W = 2 * SIDE_T + 2 * (FRAME_T + DISP_CL + 0.5) + DISP_W
DXO = W / 2 - DISP_W / 2
X_B1 = W - SIDE_T - BOARD_CL               # board's v=0 edge
X_B0 = X_B1 - BOARD_D
Z_B = FLOOR + STANDOFF_H
Z_PCB = Z_B + PCB_T
D_BACK = FACE_T + DISP_T                   # display PCB back, as depth behind the face


def face_pt(s, w):
    """Face frame (s up the slope, w outward) to (y, z)."""
    return (s * CA - w * SA, s * SA + w * CA)


def to_face(y, z):
    return (y * CA + z * SA, -y * SA + z * CA)


def board_xy(u, v):
    return X_B1 - v, Y_B0 + u


def intersect(p, d, q, e):
    den = d[0] * e[1] - d[1] * e[0]
    t = ((q[0] - p[0]) * e[1] - (q[1] - p[1]) * e[0]) / den
    return (p[0] + t * d[0], p[1] + t * d[1])


def ccw(poly):
    """Return poly ordered counter-clockwise."""
    a = sum(poly[i][0] * poly[i - 1][1] - poly[i - 1][0] * poly[i][1] for i in range(len(poly)))
    return poly if a < 0 else poly[::-1]


def overlap(p, q):
    """Separating-axis test for two convex polygons."""
    for poly in (p, q):
        for i in range(len(poly)):
            ex, ey = poly[i][0] - poly[i - 1][0], poly[i][1] - poly[i - 1][1]
            ax = (-ey, ex)
            pp = [ax[0] * x + ax[1] * y for x, y in p]
            qq = [ax[0] * x + ax[1] * y for x, y in q]
            if max(pp) <= min(qq) or max(qq) <= min(pp):
                return False
    return True


def inside(poly, pts, margin=0.0):
    poly = ccw(poly)
    for x, y in pts:
        for i in range(len(poly)):
            (ax, ay), (bx, by) = poly[i - 1], poly[i]
            L = math.hypot(bx - ax, by - ay)
            if ((bx - ax) * (y - ay) - (by - ay) * (x - ax)) / L < margin:
                return False
    return True


def rect_yz(y0, z0, y1, z1):
    return [(y0, z0), (y1, z0), (y1, z1), (y0, z1)]


def face_rect(s0, s1, w0, w1):
    return [face_pt(s0, w0), face_pt(s1, w0), face_pt(s1, w1), face_pt(s0, w1)]


DISP_SLAB = face_rect(CHIN - 2, CHIN + DISP_H + 2, -(D_BACK + DISP_BACK_DEPTH + 1.0), -FACE_T)


def board_obstacles(y_b0):
    obs = [rect_yz(y_b0 + u0, Z_PCB, y_b0 + u1, Z_PCB + h) for _, u0, _, u1, _, h in DE10_PARTS]
    obs.append(rect_yz(y_b0 - FRONT_PLUG_L, Z_PCB, y_b0, Z_PCB + FRONT_PLUG_H))
    return obs


Y_B0 = 10.0
while any(overlap(DISP_SLAB, o) for o in board_obstacles(Y_B0)):
    Y_B0 += 0.5
    assert Y_B0 < 200, "board never clears the display"
D = Y_B0 + BOARD_L + BOARD_CL + BACK_T


def solve_roof(top_margin):
    s_top = CHIN + DISP_H + top_margin
    r = face_pt(s_top, 0)
    beta = math.atan2(r[1] - BACK_H, D - r[0])
    return s_top, r, beta


TOP_M = 8.0
while True:
    S_TOP, R, BETA = solve_roof(TOP_M)
    CB, SB = math.cos(BETA), math.sin(BETA)
    RD = (CB, -SB)                          # down the roof
    RN = (SB, CB)                           # roof outward normal
    R_IN = (R[0] - ROOF_T * RN[0], R[1] - ROOF_T * RN[1])
    F_IN = face_pt(0, -FACE_T)
    FD = (CA, SA)
    P3 = intersect(F_IN, FD, R_IN, RD)      # inner ridge
    Q = intersect(F_IN, FD, R, RD)          # inner face meets outer roof
    A_IN = intersect(F_IN, FD, (0, FLOOR), (1, 0))
    C_IN = intersect(R_IN, RD, (D - BACK_T, 0), (0, 1))
    INNER = [A_IN, (D - BACK_T, FLOOR), C_IN, P3]
    plug = face_rect(CHIN + DISP_H - 11, CHIN + DISP_H + DISP_PLUG[2], -(D_BACK + DISP_PLUG[3]), -D_BACK)
    s_p3 = to_face(*P3)[0]
    if inside(INNER, plug, 1.0) and s_p3 - RIDGE_BLOCK > CHIN + DISP_H + 3:
        break
    TOP_M += 0.5
    assert TOP_M < 80, "no ridge height fits the display HDMI plug"

def clamp_back(poly):
    """Rear connectors poke into the back-wall openings; only check their height."""
    return [(min(y, D - BACK_T - 1.0), z) for y, z in poly]


assert all(inside(INNER, clamp_back(o), 0.5) for o in board_obstacles(Y_B0)), "raise BACK_H: parts hit the roof"
L_ROOF = (D - R[0]) / CB


def roof_pt(s, w):
    return (R[0] + s * RD[0] + w * RN[0], R[1] + s * RD[1] + w * RN[1])


def z_roof_in(y):
    return R_IN[1] + (y - R_IN[0]) * (-SB / CB)


# ---------------------------------------------------------------- frames
def frame(origin, e1, e2, e3):
    m = Matrix.Identity(4)
    for i in range(3):
        m[i][0], m[i][1], m[i][2], m[i][3] = e1[i], e2[i], e3[i], origin[i]
    assert m.to_3x3().determinant() > 0
    return m


YZX = frame((0, 0, 0), (0, 1, 0), (0, 0, 1), (1, 0, 0))             # (y, z) profile, extrude along x
XZ = frame((0, 0, 0), (1, 0, 0), (0, 0, 1), (0, -1, 0))             # (x, z), extrude along -y
FACE = frame((0, 0, 0), (1, 0, 0), (0, CA, SA), (0, -SA, CA))      # (x, s), extrude along w
FACE_XW = frame((0, 0, 0), (1, 0, 0), (0, -SA, CA), (0, -CA, -SA))  # (x, w), extrude along -s
ROOF = frame((0, R[0], R[1]), (1, 0, 0), (0, CB, -SB), (0, SB, CB))
ROOF_XW = frame((0, R[0], R[1]), (1, 0, 0), (0, SB, CB), (0, -CB, SB))


# ---------------------------------------------------------------- mesh helpers
def prism(name, ring, z0, z1, coll, m=None, ring_top=None):
    """Extrude a polygon from local z0 to z1, then place it with matrix m."""
    top = ring_top or ring
    a = sum(ring[i - 1][0] * ring[i][1] - ring[i][0] * ring[i - 1][1] for i in range(len(ring)))
    if a < 0:
        ring, top = ring[::-1], top[::-1]
    n = len(ring)
    verts = [(x, y, z0) for x, y in ring] + [(x, y, z1) for x, y in top]
    faces = [list(reversed(range(n))), list(range(n, 2 * n))]
    faces += [[i, (i + 1) % n, n + (i + 1) % n, n + i] for i in range(n)]
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    if m is not None:
        me.transform(m)
    me.validate()
    ob = bpy.data.objects.new(name, me)
    coll.objects.link(ob)
    return ob


def rect(x0, y0, x1, y1):
    return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


def rrect(x0, y0, x1, y1, r):
    pts = []
    for cx, cy, a0 in ((x1 - r, y0 + r, -90), (x1 - r, y1 - r, 0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180)):
        for i in range(9):
            a = math.radians(a0 + i * 90 / 8)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


def circle(cx, cy, r):
    return [(cx + r * math.cos(2 * math.pi * i / SEG), cy + r * math.sin(2 * math.pi * i / SEG)) for i in range(SEG)]


def new_coll(name, parent=None):
    c = bpy.data.collections.new(name)
    (parent or bpy.context.scene.collection).children.link(c)
    return c


def solidify(target, steps):
    """Apply boolean steps [(op, collection)] in order and bake the result into target."""
    for i, (op, coll) in enumerate(steps):
        mod = target.modifiers.new(f"b{i}", "BOOLEAN")
        mod.operation = op
        mod.operand_type = "COLLECTION"
        mod.collection = coll
        mod.solver = "EXACT"
    dg = bpy.context.evaluated_depsgraph_get()
    baked = bpy.data.meshes.new_from_object(target.evaluated_get(dg))
    old = target.data
    target.modifiers.clear()
    target.data = baked
    bpy.data.meshes.remove(old)
    for _, coll in steps:
        for ob in list(coll.objects):
            bpy.data.objects.remove(ob)
        bpy.data.collections.remove(coll)


def mirror_x(x0, x1):
    return W - x1, W - x0


# ---------------------------------------------------------------- panel screws
FACE_LIP = ((FLOOR + (FACE_T + LIP_W + 0.5) * CA) / SA + 0.5, CHIN - 3)
S_P3 = to_face(*P3)[0]
R_P3 = (P3[0] - R[0]) * CB - (P3[1] - R[1]) * SB  # P3 along the roof
ROOF_LIP = (L_ROOF - 22, L_ROOF - BACK_T - 1)
SCREW_X = [SIDE_T + 2.0, W - SIDE_T - 2.0]
FACE_SCREWS = [(x, s) for x in SCREW_X for s in (sum(FACE_LIP) / 2, S_P3 - RIDGE_BLOCK / 2)]
ROOF_SCREWS = [(x, s) for x in SCREW_X for s in (R_P3 + RIDGE_BLOCK / 2, sum(ROOF_LIP) / 2)]
DISP_BOSSES = [(DXO + x, CHIN + s) for x in (15.0, DISP_W - 15.0) for s in (-5.0, DISP_H + 5.0)]


# ---------------------------------------------------------------- parts
def lip(name, xw_frame, s0, s1, depth, coll):
    for side, (x0, x1) in (("l", (SIDE_T - 0.5, SIDE_T + LIP_W)), ("r", mirror_x(SIDE_T - 0.5, SIDE_T + LIP_W))):
        wall = x0 if side == "l" else x1
        tip = x1 if side == "l" else x0
        tri = [(wall, -depth), (tip, -depth), (wall, -depth - LIP_W - 0.5)]
        prism(f"{name}_{side}", tri, -s1, -s0, coll, xw_frame)


def build_base(coll):
    outer = [(0, 0), (D, 0), (D, BACK_H), R]
    base = prism("base", outer, 0, SIDE_T, coll, YZX)
    add = new_coll("base_add")
    prism("side_r", outer, W - SIDE_T, W, add, YZX)
    floor = [(0, 0), (D, 0), (D, FLOOR), (FLOOR * CA / SA, FLOOR)]
    prism("floor", floor, SIDE_T - 0.5, W - SIDE_T + 0.5, add, YZX)
    back = [(D - BACK_T, 0), (D, 0), (D, z_roof_in(D)), (D - BACK_T, z_roof_in(D - BACK_T))]
    prism("back", back, SIDE_T - 0.5, W - SIDE_T + 0.5, add, YZX)
    lip("face_lip", FACE_XW, *FACE_LIP, FACE_T, add)
    lip("roof_lip", ROOF_XW, *ROOF_LIP, ROOF_T, add)
    a = (P3[0] - RIDGE_BLOCK * CA, P3[1] - RIDGE_BLOCK * SA)
    b = (P3[0] + RIDGE_BLOCK * CB, P3[1] - RIDGE_BLOCK * SB)
    for side, (x0, x1) in (("l", (SIDE_T - 0.5, SIDE_T + LIP_W)), ("r", mirror_x(SIDE_T - 0.5, SIDE_T + LIP_W))):
        prism(f"ridge_block_{side}", [P3, a, b], x0, x1, add, YZX)
    for i, (u, v) in enumerate(HOLES):
        x, y = board_xy(u, v)
        prism(f"standoff{i}", circle(x, y, STANDOFF_R), FLOOR - 0.5, Z_B, add)

    cut = new_coll("base_cut")
    for i, (u, v) in enumerate(HOLES):
        x, y = board_xy(u, v)
        prism(f"pilot{i}", circle(x, y, PILOT_D / 2), Z_B - PILOT_DEPTH, Z_B + 1, cut)
    for name, lo, hi, zc, w, h in BACK_PORTS:
        xc = X_B1 - (lo + hi) / 2
        z0 = max(Z_PCB + zc - h / 2, FLOOR + 0.8)
        prism(name, rrect(xc - w / 2, z0, xc + w / 2, Z_PCB + zc + h / 2, 1.0), -(D + 1), -(D - BACK_T - 1), cut, XZ)
    zc = FLOOR + 14.0
    xdc = SIDE_T + 14.0
    prism("panel_dc", circle(xdc, zc, BACK_PANEL_DC_D / 2), -(D + 1), -(D - BACK_T - 1), cut, XZ)
    uw, uh, pitch, sd = BACK_PANEL_USB
    xu = xdc + 12 + pitch / 2 + sd
    prism("panel_usb", rrect(xu - uw / 2, zc - uh / 2, xu + uw / 2, zc + uh / 2, 1.0), -(D + 1), -(D - BACK_T - 1),
          cut, XZ)
    for j in (-1, 1):
        prism(f"panel_usb_screw{j}", circle(xu + j * pitch / 2, zc, sd / 2), -(D + 1), -(D - BACK_T - 1), cut, XZ)
    prism("board_sd", rrect(Y_B0 + BOARD_SD_U[0], FLOOR + 1.0, Y_B0 + BOARD_SD_U[1], Z_PCB, 1.0),
          W - SIDE_T - 1, W + 1, cut, YZX)
    x = X_B0 + 10
    while x + 2 <= X_B1 - 10:
        prism(f"floor_vent{x:.0f}", rrect(x, Y_B0 + 25, x + 2, Y_B0 + 80, 0.99), -1, FLOOR + 1, cut)
        x += 5
    for i, (x, s) in enumerate(FACE_SCREWS):
        prism(f"face_pilot{i}", circle(x, s, PANEL_PILOT_D / 2), -FACE_T - 6, -FACE_T + 0.1, cut, FACE)
    for i, (x, s) in enumerate(ROOF_SCREWS):
        prism(f"roof_pilot{i}", circle(x, s, PANEL_PILOT_D / 2), -ROOF_T - 6, -ROOF_T + 0.1, cut, ROOF)
    solidify(base, [("UNION", add), ("DIFFERENCE", cut)])
    return base


def build_face(coll):
    x0, x1 = SIDE_T + PANEL_GAP, W - SIDE_T - PANEL_GAP
    p1 = (FLOOR * CA / SA, FLOOR)
    face = prism("face", [p1, A_IN, Q, R], x0, x1, coll, YZX)
    add = new_coll("face_add")
    fx0, fx1 = DXO - DISP_CL, DXO + DISP_W + DISP_CL
    fs0, fs1 = CHIN - DISP_CL, CHIN + DISP_H + DISP_CL
    t = FRAME_T
    for i, r in enumerate([(fx0 - t, fs0 - t, fx1 + t, fs0), (fx0 - t, fs1, fx1 + t, fs1 + t),
                           (fx0 - t, fs0 - t, fx0, fs1 + t), (fx1, fs0 - t, fx1 + t, fs1 + t)]):
        prism(f"frame{i}", rect(*r), -D_BACK, -FACE_T + 0.5, add, FACE)
    for i, (x, s) in enumerate(DISP_BOSSES):
        prism(f"boss{i}", circle(x, s, BOSS_R), -D_BACK - 1.5, -FACE_T + 0.5, add, FACE)
    cut = new_coll("face_cut")
    xc, sc = W / 2, CHIN + DISP_H / 2
    hw, hh, c = DISP_VA[0] / 2, DISP_VA[1] / 2, 1.5
    prism("window", rect(xc - hw, sc - hh, xc + hw, sc + hh), -FACE_T - 0.5, 0.01, cut, FACE,
          ring_top=rect(xc - hw - c, sc - hh - c, xc + hw + c, sc + hh + c))
    for i, (x, s) in enumerate(FACE_SCREWS):
        prism(f"hole{i}", circle(x, s, PANEL_HOLE_D / 2), -FACE_T - 1, 1, cut, FACE)
        prism(f"cbore{i}", circle(x, s, PANEL_CBORE_D / 2), -PANEL_CBORE_H, 1, cut, FACE)
    for i, (x, s) in enumerate(DISP_BOSSES):
        prism(f"boss_pilot{i}", circle(x, s, BOSS_PILOT_D / 2), -D_BACK - 2.5, -D_BACK + 4.5, cut, FACE)
    solidify(face, [("UNION", add), ("DIFFERENCE", cut)])
    return face


def build_roof(coll):
    x0, x1 = SIDE_T + PANEL_GAP, W - SIDE_T - PANEL_GAP
    roof = prism("roof", [Q, (D, BACK_H), (D, z_roof_in(D)), P3], x0, x1, coll, YZX)
    cut = new_coll("roof_cut")
    for i, (x, s) in enumerate(ROOF_SCREWS):
        prism(f"hole{i}", circle(x, s, PANEL_HOLE_D / 2), -ROOF_T - 1, 1, cut, ROOF)
        prism(f"cbore{i}", circle(x, s, PANEL_CBORE_D / 2), -PANEL_CBORE_H, 1, cut, ROOF)
    x = X_B0 + 8
    while x + 2 <= X_B1 - 12:
        prism(f"vent{x:.0f}", rrect(x, Y_B0 + 40, x + 2, Y_B0 + 85, 0.99), 0, 300, cut)
        x += 4
    solidify(roof, [("DIFFERENCE", cut)])
    return roof


def build_de10(coll):
    """Rough DE10-Nano model for fit checks; not for printing."""

    def b(name, u0, v0, u1, v1, z0, z1, color):
        (xa, ya), (xb, yb) = board_xy(u0, v0), board_xy(u1, v1)
        prism(name, rect(min(xa, xb), min(ya, yb), max(xa, xb), max(ya, yb)), z0, z1, coll).color = color

    b("de10_pcb", 0, 0, BOARD_L, BOARD_D, Z_B, Z_PCB, (0.05, 0.35, 0.6, 1))
    for name, u0, v0, u1, v1, h in DE10_PARTS:
        metal = name in ("hdmi", "ethernet", "uart_usb", "usb_otg", "usb_blaster")
        b(name, u0, v0, u1, v1, Z_PCB, Z_PCB + h, (0.75, 0.75, 0.78, 1) if metal else (0.08, 0.08, 0.08, 1))
    b("board_microsd", 7.0, -1.5, 22.0, 14.0, Z_B - 2.0, Z_B, (0.75, 0.75, 0.78, 1))


def build_display(coll):
    """Rough RR050 model for fit checks; not for printing."""

    def b(name, x0, y0, x1, y1, w0, w1, color):
        prism(name, rect(DXO + x0, CHIN + y0, DXO + x1, CHIN + y1), w0, w1, coll, FACE).color = color

    b("disp_pcb", 0, 0, DISP_W, DISP_H, -D_BACK, -D_BACK + 1.6, (0.1, 0.15, 0.6, 1))
    b("disp_lcd", 0.2, 1.0, DISP_W - 0.2, DISP_H - 1.0, -D_BACK + 1.6, -FACE_T - 0.05, (0.75, 0.75, 0.78, 1))
    b("disp_active", DISP_W / 2 - 54, DISP_H / 2 - 32.4, DISP_W / 2 + 54, DISP_H / 2 + 32.4, -FACE_T - 0.05,
      -FACE_T, (0.02, 0.02, 0.05, 1))
    for name, x0, y0, x1, y1, depth in DISP_BACK:
        b(f"disp_{name}", x0, y0, x1, y1, -D_BACK - depth, -D_BACK, (0.08, 0.08, 0.08, 1))


# ---------------------------------------------------------------- output
def export_stl(ob, path, matrix):
    """Export ob transformed by matrix, moved so it sits on z=0 at the origin."""
    me = ob.data.copy()
    me.transform(matrix)
    lo = [min(v.co[i] for v in me.vertices) for i in range(3)]
    me.transform(Matrix.Translation((-lo[0], -lo[1], -lo[2])))
    tmp = bpy.data.objects.new(ob.name + "_print", me)
    bpy.context.scene.collection.objects.link(tmp)
    bpy.ops.object.select_all(action="DESELECT")
    tmp.select_set(True)
    bpy.context.view_layer.objects.active = tmp
    bpy.ops.wm.stl_export(filepath=path, export_selected_objects=True)
    bpy.data.objects.remove(tmp)
    bpy.data.meshes.remove(me)


def aim(cam, loc, target):
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()


def render(path):
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.abspath(argv[0] if argv else os.path.join(here, "..", "..", "..", "..", "build", "enclosure"))
    os.makedirs(out, exist_ok=True)

    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob)

    parts = new_coll("enclosure")
    base, face, roof = build_base(parts), build_face(parts), build_roof(parts)
    base.color = (0.82, 0.82, 0.84, 1)
    face.color = (0.15, 0.15, 0.17, 1)
    roof.color = (0.35, 0.35, 0.38, 1)
    build_de10(new_coll("ref_de10"))
    display = new_coll("ref_display")
    build_display(display)

    for ob in (base, face, roof):
        print(f"{ob.name}: {len(ob.data.vertices)} verts, {len(ob.data.polygons)} faces")
    print(f"outer W {W:.1f} x D {D:.1f} x H {R[1]:.1f} mm; screen {ALPHA:.0f} deg, roof {math.degrees(BETA):.1f} deg; "
          f"board front at y={Y_B0:.1f}, face top margin {TOP_M:.1f}")

    export_stl(base, os.path.join(out, "base.stl"), Matrix.Identity(4))
    flip = Matrix.Rotation(math.pi, 4, "X")
    export_stl(face, os.path.join(out, "face.stl"), flip @ FACE.inverted())
    export_stl(roof, os.path.join(out, "roof.stl"), flip @ ROOF.inverted())

    scene = bpy.context.scene
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    cam.data.clip_end = 5000
    scene.collection.objects.link(cam)
    scene.camera = cam
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "STUDIO"
    scene.display.shading.color_type = "OBJECT"
    scene.display.shading.show_cavity = True
    scene.render.resolution_x, scene.render.resolution_y = 1600, 1000
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 0.001
    scene.unit_settings.length_unit = "MILLIMETERS"

    centre = (W / 2, D / 2, R[1] / 2.5)
    aim(cam, (W / 2 + 170, -260, 210), centre)
    render(os.path.join(out, "preview_front.png"))
    aim(cam, (W / 2 - 190, D + 230, 170), centre)
    render(os.path.join(out, "preview_back.png"))

    cam.data.type = "ORTHO"
    cam.data.ortho_scale = max(D, R[1]) * 1.2
    cam.data.clip_start = 300 + W / 2
    aim(cam, (-300, D / 2, R[1] / 2), (0, D / 2, R[1] / 2))
    render(os.path.join(out, "preview_section.png"))
    cam.data.type = "PERSP"
    cam.data.clip_start = 0.1

    fn = Vector((0, -SA, CA))
    rn = Vector((0, RN[0], RN[1]))
    moves = [(face, fn * 60), (roof, rn * 70)] + [(o, fn * 30) for o in display.objects]
    for ob, dv in moves:
        ob.location = dv
    aim(cam, (W / 2 + 260, -330, 330), (W / 2, D / 2, R[1] / 2))
    render(os.path.join(out, "preview_exploded.png"))
    for ob, _ in moves:
        ob.location = (0, 0, 0)

    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(out, "de10nano_enclosure.blend"))
    print("wrote", out)


main()
