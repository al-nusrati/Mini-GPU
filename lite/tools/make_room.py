"""Builds models/room.obj + room.mtl: a small furnished room (diorama style:
floor + back wall + left wall, open at the front/right so the camera sees in).
Y is up, the open side faces +Z (Blender export axes: -Z forward, Y up).
Every face is wound counter-clockwise seen from the side it should be seen from."""
import sys

V, F = [], []          # vertices, (i0, i1, i2, material)
MATS = {
    "floor_a": (0.80, 0.62, 0.40), "floor_b": (0.62, 0.44, 0.26),
    "wall":    (0.92, 0.88, 0.78), "wall_l":  (0.85, 0.90, 0.95),
    "window":  (0.45, 0.75, 1.00), "frame":   (0.95, 0.95, 0.95),
    "table":   (0.55, 0.33, 0.18), "chair":   (0.85, 0.25, 0.22),
    "shelf":   (0.40, 0.26, 0.15), "book_r":  (0.90, 0.20, 0.20),
    "book_g":  (0.25, 0.75, 0.35), "book_b":  (0.25, 0.40, 0.90),
    "book_y":  (0.95, 0.80, 0.20), "lamp":    (1.00, 0.90, 0.40),
    "pole":    (0.30, 0.30, 0.32), "rug":     (0.55, 0.25, 0.55),
}

def sub(a, b): return [a[i] - b[i] for i in range(3)]
def cross(a, b): return [a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]]
def dot(a, b): return sum(a[i]*b[i] for i in range(3))

def quad(p, nrm, mat):
    """4 corners in order around the quad; flipped if needed so the face normal = nrm."""
    if dot(cross(sub(p[1], p[0]), sub(p[2], p[0])), nrm) < 0:
        p = [p[0], p[3], p[2], p[1]]
    base = len(V)
    V.extend(p)
    F.append((base, base + 1, base + 2, mat))
    F.append((base, base + 2, base + 3, mat))

def box(x0, y0, z0, x1, y1, z1, mat, skip=()):
    """axis-aligned box, normals outward. skip: faces to leave out ('-y' = bottom...)."""
    faces = {
        "+x": ([(x1,y0,z0),(x1,y1,z0),(x1,y1,z1),(x1,y0,z1)], (1,0,0)),
        "-x": ([(x0,y0,z0),(x0,y0,z1),(x0,y1,z1),(x0,y1,z0)], (-1,0,0)),
        "+y": ([(x0,y1,z0),(x0,y1,z1),(x1,y1,z1),(x1,y1,z0)], (0,1,0)),
        "-y": ([(x0,y0,z0),(x1,y0,z0),(x1,y0,z1),(x0,y0,z1)], (0,-1,0)),
        "+z": ([(x0,y0,z1),(x1,y0,z1),(x1,y1,z1),(x0,y1,z1)], (0,0,1)),
        "-z": ([(x0,y0,z0),(x0,y1,z0),(x1,y1,z0),(x1,y0,z0)], (0,0,-1)),
    }
    for k, (p, n) in faces.items():
        if k not in skip:
            quad([list(q) for q in p], n, mat)

# ---- room shell: x -2..2, y 0..2.4, z -2..2 ---------------------------------
X0, X1, Y1, Z0, Z1 = -2.0, 2.0, 2.4, -2.0, 2.0
T = 8                                           # floor: 8 x 8 checker tiles
for i in range(T):
    for j in range(T):
        xa, xb = X0 + i*(X1-X0)/T, X0 + (i+1)*(X1-X0)/T
        za, zb = Z0 + j*(Z1-Z0)/T, Z0 + (j+1)*(Z1-Z0)/T
        quad([[xa,0,za],[xb,0,za],[xb,0,zb],[xa,0,zb]], (0,1,0), "floor_a" if (i+j) % 2 else "floor_b")
for i in range(4):                              # back wall (normal +z, into the room)
    for j in range(3):
        xa, xb = X0 + i, X0 + i + 1
        ya, yb = j*Y1/3, (j+1)*Y1/3
        quad([[xa,ya,Z0],[xb,ya,Z0],[xb,yb,Z0],[xa,yb,Z0]], (0,0,1), "wall")
for i in range(4):                              # left wall (normal +x)
    for j in range(3):
        za, zb = Z0 + i, Z0 + i + 1
        ya, yb = j*Y1/3, (j+1)*Y1/3
        quad([[X0,ya,za],[X0,ya,zb],[X0,yb,zb],[X0,yb,za]], (1,0,0), "wall_l")
# window on the left wall (a thin frame box + glass slightly in front)
box(X0, 1.0, -0.9, X0 + 0.04, 2.0, 0.9, "frame", skip=("-x",))
quad([[X0+0.05,1.08,-0.82],[X0+0.05,1.08,0.82],[X0+0.05,1.92,0.82],[X0+0.05,1.92,-0.82]], (1,0,0), "window")
# rug
quad([[-0.9,0.01,-0.2],[1.3,0.01,-0.2],[1.3,0.01,1.4],[-0.9,0.01,1.4]], (0,1,0), "rug")

# ---- table -------------------------------------------------------------------
box(-0.6, 0.72, 0.0, 1.0, 0.82, 1.0, "table")
for lx, lz in [(-0.55, 0.05), (0.88, 0.05), (-0.55, 0.88), (0.88, 0.88)]:
    box(lx, 0.0, lz, lx + 0.07, 0.72, lz + 0.07, "table", skip=("-y", "+y"))
# ---- chair (beside the table, facing it) -------------------------------------
box(1.15, 0.45, 0.20, 1.65, 0.52, 0.75, "chair")
box(1.58, 0.52, 0.20, 1.65, 1.15, 0.75, "chair", skip=("-y",))
for lx, lz in [(1.17, 0.22), (1.57, 0.22), (1.17, 0.67), (1.57, 0.67)]:
    box(lx, 0.0, lz, lx + 0.06, 0.45, lz + 0.06, "chair", skip=("-y", "+y"))
# ---- bookshelf against the back wall -----------------------------------------
SX0, SX1, SZ0, SZ1 = -1.7, -0.2, -2.0, -1.6
box(SX0, 0.0, SZ0, SX0 + 0.06, 1.8, SZ1, "shelf", skip=("-y", "-z"))
box(SX1 - 0.06, 0.0, SZ0, SX1, 1.8, SZ1, "shelf", skip=("-y", "-z"))
for k, y in enumerate([0.0, 0.6, 1.2, 1.74]):
    box(SX0 + 0.06, y, SZ0, SX1 - 0.06, y + 0.06, SZ1, "shelf", skip=("-z",) + (("-y",) if k == 0 else ()))
books = ["book_r", "book_b", "book_g", "book_y", "book_b", "book_r", "book_y"]
for row, y in enumerate([0.06, 0.66, 1.26]):
    x = SX0 + 0.10
    for k in range(5 + row % 2):
        w = 0.13 + 0.04 * ((k + row) % 3)
        h = 0.36 + 0.08 * ((k * 2 + row) % 3)
        if x + w > SX1 - 0.1:
            break
        box(x, y, SZ0 + 0.04, x + w, y + h, SZ1 - 0.04, books[(k + row * 2) % len(books)], skip=("-y", "-z"))
        x += w + 0.03
# ---- floor lamp in the right back corner ------------------------------------
box(1.45, 0.0, -1.55, 1.75, 0.05, -1.25, "pole", skip=("-y",))
box(1.55, 0.05, -1.45, 1.65, 1.6, -1.35, "pole", skip=("-y",))
box(1.35, 1.6, -1.65, 1.85, 2.0, -1.15, "lamp")

# ---- write -------------------------------------------------------------------
out = sys.argv[1] if len(sys.argv) > 1 else "models/room.obj"
name = out.replace("\\", "/").rsplit("/", 1)[-1][:-4]
with open(out, "w", newline="\n") as f:
    f.write(f"# {name}: furnished room for Mini GPU, {len(F)} triangles (generated by mk_room.py)\n")
    f.write(f"mtllib {name}.mtl\no {name}\n")
    for v in V:
        f.write("v %.4f %.4f %.4f\n" % tuple(v))
    cur = None
    for a, b, c, m in F:
        if m != cur:
            f.write(f"usemtl {m}\n"); cur = m
        f.write(f"f {a+1} {b+1} {c+1}\n")
with open(out[:-4] + ".mtl", "w", newline="\n") as f:
    for m, (r, g, b) in MATS.items():
        f.write(f"newmtl {m}\nKd {r:.3f} {g:.3f} {b:.3f}\n\n")
print(f"{out}: {len(V)} vertices, {len(F)} triangles")
