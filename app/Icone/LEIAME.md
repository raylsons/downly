# Ícone do Downly (provisório, aguardando aprovação)

| Arquivo | O que é |
| --- | --- |
| `simbolo.svg` | Símbolo redesenhado em vetor, fundo transparente (8 caminhos, 6 degradês, sem bitmap) |
| `icone.svg` | Ícone 1024×1024 no grid do macOS: corpo de 824 px com cantos contínuos, margem de 100 px e sombra leve |
| `icone-16px.svg`, `icone-32px.svg`, `icone-64px.svg` | Versões simplificadas para tamanhos pequenos (símbolo maior, fita mais grossa, sem as sombras internas em 16 e 32) |
| `AppIcon.appiconset/` | Pronto para copiar para `Assets.xcassets`: 16 a 1024 px, sRGB, `Contents.json` |
| `AppIcon.icon/` | Versão em camadas do Icon Composer (opcional): fundo claro e duas camadas da fita, sem moldura; o sistema aplica a máscara |
| `comparacao.png` | Original e vetor lado a lado na mesma escala, com sobreposição, diferença e o desvio medido |
| `previa.png` | Ícone em todos os tamanhos sobre fundo claro e escuro |
| `gerador/` | Scripts que geram os SVGs a partir das medidas da logo (referência; usam caminhos temporários) |

Tamanhos no `AppIcon.appiconset`: 16 usa `icone-16px.svg`; 32 (16@2x e 32@1x) usa `icone-32px.svg`; 64 (32@2x) usa `icone-64px.svg`; 128 em diante usa `icone.svg`.

Para usar as camadas no macOS 26 ou mais novo, ponha `AppIcon.icon` no projeto com o mesmo nome do conjunto (`AppIcon`). O `actool` gera o ícone com Liquid Glass a partir dele e usa o `AppIcon.appiconset` como alternativa nos sistemas anteriores.
