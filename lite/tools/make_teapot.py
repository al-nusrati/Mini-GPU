# tools/make_teapot.py  -  decimates the Utah teapot (Newell 1975; mesh from github.com/alecjacobson/common-3d-test-models)
# usage: pip install trimesh pyfqmr ; python tools/make_teapot.py teapot_full.obj models
import sys, numpy as np, trimesh, pyfqmr
src, outdir = sys.argv[1], sys.argv[2]
m=trimesh.Trimesh(*[trimesh.load(src,process=False).__getattribute__(k) for k in ('vertices','faces')],process=True)
m.merge_vertices()
def write(path, V, F, mat, kd):
    name=path.rsplit('/',1)[-1].rsplit('.',1)[0]
    with open(path,'w',newline='\n') as f:
        f.write(f"# {name}: Utah teapot (Newell 1975), decimated for Mini GPU, {len(F)} triangles\n")
        f.write(f"mtllib {name}.mtl\no {name}\n")
        for v in V: f.write("v %.5f %.5f %.5f\n"%tuple(v))
        f.write(f"usemtl {mat}\n")
        for a,b,c in F: f.write(f"f {a+1} {b+1} {c+1}\n")
    with open(path[:-4]+'.mtl','w',newline='\n') as f:
        f.write(f"newmtl {mat}\nKd {kd[0]:.3f} {kd[1]:.3f} {kd[2]:.3f}\n")
for target,name in [(2000,'teapot'),(2000,'teapot_lod2000'),(100,'teapot_lod100'),(250,'teapot_lod250'),(500,'teapot_lod500'),(1000,'teapot_lod1000')]:
    s=pyfqmr.Simplify(); s.setMesh(m.vertices.astype(np.float64), m.faces.astype(np.int32))
    s.simplify_mesh(target_count=target, aggressiveness=7, preserve_border=(target >= 250), verbose=0)
    V,F,_=s.getMesh()
    write(f"{outdir}/{name}.obj",V,F,'porcelain',(0.35,0.62,0.95))
    print(name,len(F))
