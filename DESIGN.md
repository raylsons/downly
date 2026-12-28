# Design do Downly

Nativo, limpo e discreto. A cor vem da logo e das miniaturas; o resto é neutro. Se este texto e as imagens de `design/telas/` divergirem, valem as imagens.

## Cores

| Papel | Token no `.pen` | Claro | Escuro |
| --- | --- | --- | --- |
| Fundo da janela | `janela` | `#FFFFFF` | `#1C1C2E` |
| Barra superior e área de soltar | `barra` | `#F7F7FB` | `#252539` |
| Campos, trilho da barra, botão secundário | `campo` | `#ECECF3` | `#36364E` |
| Texto principal | `tinta` | `#25253D` | `#F5F5FA` |
| Texto de apoio e ícones | `tinta2` | `#5F5F78` | `#ABABC2` |
| Divisórias | `linha` | `#E4E4ED` | `#36364C` |
| Coral: seleção, foco, início do degradê | `destaque` | `#FF6464` | `#FF7A6E` |
| Âmbar: fim do degradê | `destaque2` | `#FFB347` | `#FFB347` |
| Texto sobre coral ou âmbar | `sobreDestaque` | `#25253D` | `#25253D` |
| Fundo da opção selecionada | `destaqueSuave` | `#FFF2ED` | `#3B2A38` |
| Segmento ativo | `segmento` | `#FFFFFF` | `#5A5A76` |
| Concluído | `pronto` | `#0C7D70` | `#3DD6C0` |
| Erro | `erro` | `#B01640` | `#FF8FA3` |

- O degradê coral → âmbar, da esquerda para a direita, aparece só no botão principal e na barra de progresso.
- Texto sobre o degradê é sempre azul-marinho. Branco não tem contraste suficiente.
- Coral não é cor de texto. Links e ações em texto usam `tinta` em negrito.

## Tipografia

Quicksand em tudo, no lugar da fonte do sistema.

| Uso | Tamanho | Peso |
| --- | --- | --- |
| Porcentagem do download | 32 | 700 |
| Chamada da tela inicial | 22 | 700 |
| Nome da playlist | 20 | 700 |
| Título do vídeo, títulos de seção | 17 | 700 |
| Formato (1080p, M4A), título em andamento | 15 | 700 |
| Botão principal | 14 | 700 |
| Título na lista | 14 | 600 |
| Texto de interface | 13 | 500 a 700 |
| Apoio (artista, detalhe) | 12 | 500 |

Use algarismos de largura fixa em porcentagem, tempo e tamanho, se a fonte permitir, para os números não tremerem.

## Medidas

- Janela: 560 de largura, altura conforme o conteúdo, margem interna de 20.
- Barra superior: 52 de altura. Campo de link: 32, raio 9.
- Prévia: 520×292 (16:9), raio 12. Capa de música: 292×292, raio 12.
- Botão principal: 40 de altura, raio 10. Secundário: 32, raio 8.
- Vídeo/Música: 36 de altura, raio 10, segmento com raio 8.
- Opção de qualidade: 62 de altura, raio 10, três por linha, borda coral de 1,5 quando selecionada.
- Linha de lista: 52 de altura, capa 40×40 com raio 6, 12 entre os itens.
- Barra de progresso: 8 de altura no item principal, 6 na fila (140 de largura), pontas redondas.
- Caixa de seleção: 18×18, raio 5.

## Telas

| Imagem | O que acontece |
| --- | --- |
| `1-colar-link` | Primeira abertura. A área tracejada aceita um link arrastado. "Colar" lê a área de transferência |
| `2-baixar-video` | O link sobe para a barra superior; o × limpa e volta. O usuário escolhe qualidade e pasta |
| `3-baixar-musica` | Mesma estrutura, com capa quadrada e título, artista e álbum editáveis, gravados no arquivo |
| `4-escolher-da-playlist` | Itens marcados um a um. O botão sempre mostra a quantidade e o total |
| `5-baixando` | Item atual em destaque e a fila embaixo. O campo no topo aceita outro link |
| `6-baixados` | Vídeos em grade, músicas em lista. "Mostrar no Finder" aparece ao passar o mouse, como na linha "Quintal" |
| `7-link-com-problema` | O erro diz o que houve e o que fazer, no lugar da chamada inicial |
| `8` e `9` | Modo escuro de baixar e baixando. As demais seguem os mesmos tokens |

## Na hora de construir

- Os botões de fechar, minimizar e zoom são os do sistema. Não os desenhe.
- O papel de parede nas imagens é só cenário.
- Os ícones do protótipo são Lucide. No app, use os SF Symbols equivalentes.
- Siga o modo claro ou escuro do sistema.
- Ações que surgem ao passar o mouse também precisam funcionar por teclado e menu de contexto.
- Respeite "Reduzir movimento". Transições curtas, de 150 a 250 ms.
