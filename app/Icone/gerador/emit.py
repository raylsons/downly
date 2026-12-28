import numpy as np
import build
from build import T, f

def stops(lst):
    out = []
    for o, col, *op in lst:
        a = f' stop-opacity="{op[0]}"' if op else ''
        out.append(f'<stop offset="{f(o)}" stop-color="{col}"{a}/>')
    return ''.join(out)

def lin(id, p0, p1, st):
    x0, y0 = T(p0); x1, y1 = T(p1)
    return (f'<linearGradient id="{id}" gradientUnits="userSpaceOnUse" x1="{f(x0)}" y1="{f(y0)}" '
            f'x2="{f(x1)}" y2="{f(y1)}">{stops(st)}</linearGradient>')

def rad(id, c, r, st, fc=None):
    x, y = T(c); extra = ''
    if fc is not None:
        fx, fy = T(fc); extra = f' fx="{f(fx)}" fy="{f(fy)}"'
    return (f'<radialGradient id="{id}" gradientUnits="userSpaceOnUse" cx="{f(x)}" cy="{f(y)}" r="{f(r)}"{extra}>'
            f'{stops(st)}</radialGradient>')

ORDER = ['V', 'salmon', 'coral', 'coral_fold', 'teal', 'band2', 'band2_fold', 'wave']

def svg(sh, fills, defs='', viewbox='0 0 312 412', size=None, inner_only=False, extra_attr='', grow=0):
    body = []
    for k in ORDER:
        if k in fills and fills[k]:
            st = f' stroke="{fills[k]}" stroke-width="{grow}" stroke-linejoin="round"' if grow else ''
            body.append(f'<path id="{k}" d="{sh[k]}" fill="{fills[k]}"{st}/>')
    g = (f'<defs>{defs}</defs>' if defs else '') + ''.join(body)
    if inner_only: return g
    w, h = size if size else viewbox.split()[2:]
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{viewbox}" width="{w}" height="{h}"{extra_attr}>'
            f'{g}</svg>')
