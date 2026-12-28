"""Geometria do símbolo do Downly, em coordenadas de pixel da logo original
(centro do pixel = inteiro). Medidas tiradas de marca/logo-original.png."""
import numpy as np
from bez import bez, fit_curve

def U(deg):
    a = np.radians(deg); return np.array([np.cos(a), np.sin(a)])
def ang(c, p):
    return np.degrees(np.arctan2(p[1]-c[1], p[0]-c[0]))
def norm(v): return v/np.linalg.norm(v)

# ---- gota (fita de 45 px) ----
C0 = np.array([959.30, 492.52]); rD = 153.80; rI = 108.62
hw = (rD-rI)/2; rc = (rD+rI)/2
A = np.array([959.30, 262.40])                     # centro do vértice
s = rc/np.linalg.norm(C0-A); c = np.sqrt(1-s*s)
uR = np.array([s, c]); uL = np.array([-s, c])          # direção dos braços (para baixo)
nR = np.array([c, -s]); nL = np.array([-c, -s])        # normais para fora
L_E = 131.9; E = A+L_E*uR                               # ponta direita do Λ
Vi = A+np.array([0, hw/s])                              # vértice interno
TD = C0+rD*nL; TI = C0+rI*nL                            # tangências do braço coral
tT = (C0-A)@uL
# tampa dobrada do braço coral: círculo medido, tangente à borda externa do braço
Cc = np.array([931.92, 312.09])
rho = hw-(Cc-A)@nL
Pt = Cc+rho*nL
# onde a tampa encontra a borda interna do braço (perto do vértice interno)
_f = Cc-Vi; _b = _f@uL; _c = _f@_f-rho*rho
Vc = Vi+(_b-np.sqrt(_b*_b-_c))*uL
# círculo interno da faixa coral (limite coral/salmão), da logo
CI = np.array([967.53, 531.94]); rCI = 139.18
# borda externa da faixa âmbar (band 2)
B2 = np.array([985.70, 504.50]); rB2 = 135.60
# onda
Cw = np.array([958.75, 474.65]); rw = 60.85; whw = 22.5
cap_dir = 142.93; Ccap = Cw+rw*U(cap_dir)
rWu = rw-whw; rWl = rw+whw
# sombra da dobra coral e da dobra âmbar
SH_C = np.array([919.44, 325.02]); rSH_C = 30.22
SH_B = np.array([1079.6, 516.1]); rSH_B = 25.8

def cc_inter(c1, r1, c2, r2):
    d = np.linalg.norm(c2-c1); a = (r1*r1-r2*r2+d*d)/(2*d); h = np.sqrt(max(r1*r1-a*a, 0))
    m = c1+a*(c2-c1)/d; p = np.array([-(c2-c1)[1], (c2-c1)[0]])/d
    return m+h*p, m-h*p

def bez_split(P, t):
    P = np.asarray(P); a = P[:-1]*(1-t)+P[1:]*t; b = a[:-1]*(1-t)+a[1:]*t; m = b[0]*(1-t)+b[1]*t
    return np.array([P[0], a[0], b[0], m]), np.array([m, b[1], a[2], P[3]])

def chain_circle_hit(segs, cc, r, inside_to_outside=True):
    """Primeira interseção da cadeia de Béziers com o círculo; devolve (i, t)."""
    for i, P in enumerate(segs):
        ts = np.linspace(0, 1, 2001); pts = bez(P, ts); f = np.hypot(*(pts-cc).T)-r
        idx = np.where(np.sign(f[:-1]) != np.sign(f[1:]))[0]
        if len(idx):
            k = idx[0]; return i, ts[k]-f[k]*(ts[k+1]-ts[k])/(f[k+1]-f[k])
    return None

def chain_chain_hit(s1, s2):
    best = None
    for i, P in enumerate(s1):
        a = bez(P, np.linspace(0, 1, 801))
        for j, Q in enumerate(s2):
            b = bez(Q, np.linspace(0, 1, 801))
            d = np.linalg.norm(a[:, None, :]-b[None, :, :], axis=2)
            k = np.unravel_index(np.argmin(d), d.shape)
            if best is None or d[k] < best[0]: best = (d[k], i, k[0]/800, j, k[1]/800)
    return best

def extend_chain_to_circle(segs, cc, r, length=12):
    """Prolonga a cadeia em linha reta (tangente final) até tocar o círculo."""
    P = segs[-1]; p = P[3]; d = norm(P[3]-P[2])
    # resolve |p + t d - cc| = r
    f = p-cc; b = f@d; cq = f@f-r*r; disc = b*b-cq
    t = -b+np.sqrt(disc) if disc >= 0 else None
    return p+t*d if t is not None and t > 0 else None

def load_chains():
    up = np.load('up2.npy'); lo = np.load('lo2.npy'); tl = np.load('tl2.npy')
    a = 30.0
    up[0] = Cw+rWu*U(a); lo[0] = Cw+rWl*U(a)
    tdir = np.array([np.sin(np.radians(a)), -np.cos(np.radians(a))])
    up_s = fit_curve(up, 0.3, t1=tdir); lo_s = fit_curve(lo, 0.35, t1=tdir)
    tl_s = fit_curve(tl, 0.3)
    return up_s, lo_s, tl_s
