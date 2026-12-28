import os, json, final, color
D=final.OUT+'/AppIcon.icon'; os.makedirs(D+'/Assets',exist_ok=True)
H=540*1024/824; CY=512+(505-512)*1024/824
def layer(keys,ids):
    inner=color.make(inner_only=True,ids=ids)
    # mantém só os paths pedidos (os gradientes ficam em defs)
    import re
    defs=re.search(r'<defs>.*?</defs>',inner).group(0)
    paths=''.join(re.findall(r'<path id="(?:%s)" [^>]*/>'%'|'.join(keys),inner))
    k=H/(final.BB[3]-final.BB[1]); bx=(final.BB[0]+final.BB[2])/2; by=(final.BB[1]+final.BB[3])/2
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'+defs+
            f'<g transform="translate(512 {CY:.2f}) scale({k:.5f}) translate({-bx:.2f} {-by:.2f})">{paths}</g></svg>')
open(D+'/Assets/fita-de-tras.svg','w').write(layer(['V','salmon','coral','coral_fold'],'a'))
open(D+'/Assets/fita-da-frente.svg','w').write(layer(['teal','band2','band2_fold','wave'],'b'))
cfg={"fill":{"automatic-gradient":"extended-srgb:0.96863,0.96863,0.98431,1.00000"},
 "groups":[
  {"name":"Frente","layers":[{"image-name":"fita-da-frente.svg","name":"fita-da-frente"}],
   "shadow":{"kind":"neutral","opacity":0.35},"translucency":{"enabled":False,"value":0.0}},
  {"name":"Trás","layers":[{"image-name":"fita-de-tras.svg","name":"fita-de-tras"}],
   "shadow":{"kind":"neutral","opacity":0.35},"translucency":{"enabled":False,"value":0.0}}],
 "supported-platforms":{"squares":["macOS"]}}
json.dump(cfg,open(D+'/icon.json','w'),indent=2,ensure_ascii=False)
