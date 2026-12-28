import color, numpy as np, os, sys
OUT=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))   # app/Icone
BB=(3.0,2.83,310.6,409.82)   # caixa do símbolo nas coordenadas internas
def squircle(x,y,w,h,r):
    k=[1.52866483,1.08849323,0.86840689,0.63149399,0.07491100,0.37282392,0.16905899]
    a,b,c,d,e,f,g=[v*r for v in k]
    X0,Y0,X1,Y1=x,y,x+w,y+h
    fm=lambda *v: ' '.join(('%.2f'%t).rstrip('0').rstrip('.') for t in v)
    p=[f'M{fm(X0+a,Y0)}',f'L{fm(X1-a,Y0)}',
       f'C{fm(X1-b,Y0,X1-c,Y0,X1-d,Y0+e)}',f'C{fm(X1-f,Y0+g,X1-g,Y0+f,X1-e,Y0+d)}',f'C{fm(X1,Y0+c,X1,Y0+b,X1,Y0+a)}',
       f'L{fm(X1,Y1-a)}',
       f'C{fm(X1,Y1-b,X1,Y1-c,X1-e,Y1-d)}',f'C{fm(X1-g,Y1-f,X1-f,Y1-g,X1-d,Y1-e)}',f'C{fm(X1-c,Y1,X1-b,Y1,X1-a,Y1)}',
       f'L{fm(X0+a,Y1)}',
       f'C{fm(X0+b,Y1,X0+c,Y1,X0+d,Y1-e)}',f'C{fm(X0+f,Y1-g,X0+g,Y1-f,X0+e,Y1-d)}',f'C{fm(X0,Y1-c,X0,Y1-b,X0,Y1-a)}',
       f'L{fm(X0,Y0+a)}',
       f'C{fm(X0,Y0+b,X0,Y0+c,X0+e,Y0+d)}',f'C{fm(X0+g,Y0+f,X0+f,Y0+g,X0+d,Y0+e)}',f'C{fm(X0+c,Y0,X0+b,Y0,X0+a,Y0)}','Z']
    return ''.join(p)
def symbol_group(cx,cy,height,simple=False,ids='',grow=0):
    k=height/(BB[3]-BB[1]); bx=(BB[0]+BB[2])/2; by=(BB[1]+BB[3])/2
    inner=color.make(inner_only=True,ids=ids,simple=simple,grow=grow)
    return f'<g transform="translate({cx:.2f} {cy:.2f}) scale({k:.5f}) translate({-bx:.2f} {-by:.2f})">{inner}</g>'
def icon_svg(simple=False,shadow=True,sym_h=540,cy=505,grow=0):
    body=squircle(100,100,824,824,185.4)
    sh=('<filter id="sombra" x="-20%" y="-20%" width="140%" height="140%">'
        '<feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity="0.28"/></filter>') if shadow else ''
    defs=('<defs>'+sh+'<linearGradient id="fundo" x1="0" y1="100" x2="0" y2="924" gradientUnits="userSpaceOnUse">'
          '<stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#F1F1F6"/></linearGradient></defs>')
    base=f'<path d="{body}" fill="url(#fundo)"'+(' filter="url(#sombra)"' if shadow else '')+'/>'
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">'
            '<title>Downly</title>'+defs+base+symbol_group(512,cy,sym_h,simple,ids='s',grow=grow)+'</svg>')
def simbolo_svg():
    vb='1.8 0.33 310 412'
    return color.make(viewbox=vb,size=('310','412'),extra_attr=' role="img" aria-label="Downly"')
if __name__=='__main__':
    os.makedirs(OUT,exist_ok=True)
    open(OUT+'/simbolo.svg','w').write(simbolo_svg())
    open(OUT+'/icone.svg','w').write(icon_svg())
    open('/tmp/downly-icone/icone-simples.svg','w').write(icon_svg(simple=True))

VARIANTS={'16':dict(simple=True,sym_h=640,cy=510,grow=16),'32':dict(simple=True,sym_h=600,cy=508,grow=8),
          '64':dict(simple=False,sym_h=570,cy=507,grow=3),'full':{}}
def write_all():
    open(OUT+'/simbolo.svg','w').write(simbolo_svg())
    open(OUT+'/icone.svg','w').write(icon_svg())
    for k in ('16','32','64'):
        open(OUT+f'/icone-{k}px.svg','w').write(icon_svg(**VARIANTS[k]))
