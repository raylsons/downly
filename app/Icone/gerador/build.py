"""Gera o símbolo do Downly em SVG a partir da geometria medida (geom.py)."""
import json, sys
import numpy as np
from geom import *
from bez import bez

OX, OY = 803, 237   # deslocamento inteiro: pixel (i,j) do SVG = pixel (803+i, 237+j) da logo
VW, VH = 312, 412
def T(p): return (p[0]+0.5-OX, p[1]+0.5-OY)
def f(v): return ('%.2f' % v).rstrip('0').rstrip('.')
def P(p): x, y = T(p); return f'{f(x)} {f(y)}'

class Path:
    def __init__(s): s.d = []; s.cur = None
    def M(s, p): s.d.append('M' + P(p)); s.cur = np.array(p); return s
    def L(s, p): s.d.append('L' + P(p)); s.cur = np.array(p); return s
    def C(s, b): s.d.append('C' + ' '.join(P(q) for q in b[1:])); s.cur = np.array(b[3]); return s
    def A(s, c, r, a0, a1):
        # arco de a0 a a1 (graus, y para baixo); a1>a0 = sentido horário na tela
        span = a1-a0
        n = int(np.ceil(abs(span)/170))
        for k in range(1, n+1):
            ak = a0+span*k/n; p = c+r*U(ak)
            s.d.append(f'A{f(r)} {f(r)} 0 0 {1 if span > 0 else 0} ' + P(p))
        s.cur = c+r*U(a1); return s
    def chain(s, segs, rev=False):
        if rev:
            for b in reversed(segs): s.C(b[::-1])
        else:
            for b in segs: s.C(b)
        return s
    def Z(s): s.d.append('Z'); return s
    def str(s): return ''.join(s.d)

def sub_chain(segs, i0, t0, i1, t1):
    """Trecho da cadeia de (i0,t0) até (i1,t1)."""
    out = []
    for i in range(i0, i1+1):
        b = segs[i]
        a = t0 if i == i0 else 0.0; e = t1 if i == i1 else 1.0
        if a > 0: b = bez_split(b, a)[1]; e = (e-a)/(1-a) if i == i1 else 1.0
        if e < 1: b = bez_split(b, e)[0]
        out.append(b)
    return out

def norm360(a): return a % 360

def build():
    up_s, lo_s, tl_s = load_chains()
    G = {}
    # ---------- pontos de interseção ----------
    D_CI = [p for p in cc_inter(C0, rD, CI, rCI) if 90 < norm360(ang(C0, p)) < 180][0]
    CI_I = [p for p in cc_inter(CI, rCI, C0, rI) if 180 < norm360(ang(C0, p)) < 240][0]
    PL = [p for p in cc_inter(B2, rB2, C0, rI) if 150 < norm360(ang(C0, p)) < 200][0]
    QB = [p for p in cc_inter(B2, rB2, C0, rD) if 20 < norm360(ang(C0, p)) < 90][0]
    # teal: prolonga a curva inferior até I/D e até a onda
    T3 = extend_chain_to_circle(tl_s, C0, rD)
    i4, t4 = chain_circle_hit(tl_s, C0, rI)
    T4 = bez(tl_s[i4], [t4])[0]
    # T1: interseção da curva do teal (prolongada para trás) com a borda inferior da onda
    p0 = tl_s[0][0]; d0 = norm(tl_s[0][0]-tl_s[0][1])
    ext = np.array([p0, p0+d0*2, p0+d0*4, p0+d0*6])
    hit = chain_chain_hit([ext], lo_s)
    T1 = bez(ext, [hit[2]])[0]; iL, tL = hit[3], hit[4]
    T2u = extend_chain_to_circle(up_s, C0, rD)
    T2l = extend_chain_to_circle(lo_s, C0, rD)
    G.update(D_CI=D_CI, CI_I=CI_I, PL=PL, QB=QB, T1=T1, T2u=T2u, T2l=T2l, T3=T3, T4=T4)

    sh = {}
    # ---------- Λ âmbar ----------
    rA = 21.95; Ca = np.array([A[0], A[1]-hw/s+rA/s])   # arredondamento do vértice (medido)
    p = Path().M(A+58*uL+hw*nL).L(Ca+rA*nL).A(Ca, rA, ang((0, 0), nL), ang((0, 0), nR))
    p.L(E+hw*nR).A(E, hw, ang((0, 0), nR), ang((0, 0), nR)+180).L(Vi).L(Vc+6*uL).Z()
    sh['V'] = p.str()
    # ---------- anel salmão ----------
    aT = norm360(ang((0, 0), nL))
    p = Path().M(TD-10*uL).L(TD).A(C0, rD, aT, 60).L(C0+rI*U(60)).A(C0, rI, 60, aT).L(TI-10*uL).Z()
    sh['salmon'] = p.str()
    # ---------- coral (braço + faixa externa) ----------
    a_vi = ang(Cc, Vc); a_pt = ang(Cc, Pt)
    if a_pt > a_vi: a_pt -= 360
    p = Path().M(Vc).A(Cc, rho, a_vi, a_pt).L(TD).A(C0, rD, aT, norm360(ang(C0, D_CI)))
    a1 = norm360(ang(CI, D_CI)); a2 = norm360(ang(CI, CI_I))
    p.A(CI, rCI, a1, a2).A(C0, rI, norm360(ang(C0, CI_I)), aT).L(Vc).Z()
    sh['coral'] = p.str()
    # sombra da dobra coral: círculo da tampa recortado pela borda interna do braço
    # meia-lua escura da dobra: dentro da tampa e fora do círculo de sombra
    P1 = min(cc_inter(Cc, rho, SH_C, rSH_C), key=lambda q: q[0])          # ponto à esquerda
    f0 = Vc-SH_C; bq = f0@uL; cq = f0@f0-rSH_C**2; P2 = Vc+(-bq-np.sqrt(bq*bq-cq))*uL
    a1 = ang(Cc, P1); a2 = ang(Cc, Vc)
    while a2 < a1: a2 += 360
    b1 = ang(SH_C, P2); b2 = ang(SH_C, P1)
    while b2 > b1: b2 -= 360
    sh['coral_fold'] = Path().M(P1).A(Cc, rho, a1, a2).L(P2).A(SH_C, rSH_C, b1, b2).Z().str()
    G.update(P1=P1, P2=P2)
    # ---------- teal ----------
    tl_T1_T4 = sub_chain(tl_s, 0, 0.0, i4, t4)
    iu, tu = 0, 0.0
    # ponto da borda superior da onda acima de T1 (x≈1050)
    for i, b in enumerate(up_s):
        ts = np.linspace(0, 1, 501); q = bez(b, ts)
        k2 = np.where(q[:, 0] >= T1[0]-2)[0]
        if len(k2): iu, tu = i, ts[k2[0]]; break
    up_part = sub_chain(up_s, iu, tu, len(up_s)-1, 1.0)
    p = Path().M(T1).L(tl_s[0][0]).chain(tl_T1_T4)
    a4 = ang(C0, T4)
    p.A(C0, rI, a4, 8).L(C0+rD*U(8)).A(C0, rD, 8, ang(C0, T2u)).L(up_s[-1][3]).chain(up_part, rev=True).L(T1).Z()
    sh['teal'] = p.str()
    # ---------- faixa âmbar (band 2) ----------
    tl_T4_end = sub_chain(tl_s, i4, t4, len(tl_s)-1, 1.0)
    aPL = norm360(ang(B2, PL)); aQB = norm360(ang(B2, QB))
    p = Path().M(PL).A(B2, rB2, aPL, aQB).A(C0, rD, norm360(ang(C0, QB)), ang(C0, T3))
    p.L(tl_s[-1][3]).chain(tl_T4_end, rev=True).A(C0, rI, ang(C0, T4), norm360(ang(C0, PL))).Z()
    sh['band2'] = p.str()
    # sombra da dobra âmbar: da curva do teal até o arco de sombra (degrau nítido na logo)
    SI = [q for q in cc_inter(SH_B, rSH_B, C0, rI) if q[1] < SH_B[1]][0]
    pR = SH_B+np.array([rSH_B, 0]); pD = np.array([C0[0]+np.sqrt(rD**2-(SH_B[1]-C0[1])**2), SH_B[1]])
    aSI = ang(SH_B, SI)
    p = Path().M(T4).chain(tl_T4_end).L(T3).A(C0, rD, ang(C0, T3), ang(C0, pD)).L(pR)
    p.A(SH_B, rSH_B, 0, aSI if aSI < 0 else aSI-360).A(C0, rI, ang(C0, SI), ang(C0, T4)).Z()
    sh['band2_fold'] = p.str()
    G.update(SI=SI)
    # ---------- onda ----------
    Ut = Cw+rWu*U(cap_dir); Lt = Cw+rWl*U(cap_dir)
    p = Path().M(Ut).A(Cw, rWu, cap_dir, 30).chain(up_s).L(T2u).A(C0, rD, ang(C0, T2u), ang(C0, T2l))
    p.L(lo_s[-1][3]).chain(lo_s, rev=True).A(Cw, rWl, 30, cap_dir).A(Ccap, whw, cap_dir, cap_dir+180).Z()
    sh['wave'] = p.str()
    return sh, G

if __name__ == '__main__':
    sh, G = build()
    for k, v in G.items(): print(k, np.round(v, 2))
    for k, v in sh.items(): print(k, len(v), v[:90])
