import build, emit, geom, sys
from emit import lin, rad
import numpy as np
def make(viewbox='0 0 312 412', size=None, inner_only=False, extra_attr='', ids='', simple=False, grow=0):
    sh,G=build.build()
    p=ids
    defs=''.join([
      lin(p+'gV',(942.9,247.6),(1049.0,387.2),[(0,'#FDBB47'),(1,'#FE6A62')]),
      lin(p+'gW',(906.8,547.4),(1097.5,430.3),[(0,'#FF6564'),(0.5,'#FF9554'),(0.85,'#FEB549'),(1,'#FFB442')]),
      rad(p+'gT',(1120,460),60,[(0,'#22CAB4'),(0.333,'#2CC8B2'),(0.667,'#2EB3A5'),(1,'#299C96')]),
      rad(p+'gB',(1100,470),160,[(0,'#EE9638'),(0.2,'#F29C3C'),(0.4,'#F8A841'),(0.6,'#FFB548'),(1,'#FFB446')]),
      lin(p+'gF',(1091.2,516.4),(1087.0,458.8),[(0,'#F2973C'),(0.5,'#EB8E32'),(1,'#E5792A')]),
      lin(p+'gC',(927.5,306.9),(946.6,288.4),[(0,'#F85B5F'),(1,'#DF4C53')]),
    ])
    fills={'V':f'url(#{p}gV)','salmon':'#FF835E','coral':'#FE6364','coral_fold':f'url(#{p}gC)',
           'teal':f'url(#{p}gT)','band2':f'url(#{p}gB)','band2_fold':f'url(#{p}gF)','wave':f'url(#{p}gW)'}
    if simple:
        for k in ('coral_fold','band2_fold'): fills.pop(k)
    return emit.svg(sh,fills,defs,viewbox=viewbox,size=size,inner_only=inner_only,extra_attr=extra_attr,grow=grow)
if __name__=='__main__':
    open(sys.argv[1],'w').write(make())
