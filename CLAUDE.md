# Downly

App de macOS para baixar vídeos e músicas do YouTube, Instagram, X e Pinterest: cola o link, vê a prévia, escolhe, baixa.

A versão 1.1.0 está pronta em `app/` (mapa do código e pendências em `app/README.md`). `app/gerar-app.sh` gera `app/Entrega/Downly.app`.

## Leia antes de começar

1. `PRODUCT.md`: o que o app faz, para quem, o que ficou de fora.
2. `DESIGN.md`: cores, fonte, medidas e comportamento de cada tela.
3. `design/telas/*.png`: a referência visual. Abra a imagem da tela antes de construí-la.

## Pastas

| Caminho | Conteúdo |
| --- | --- |
| `design/telas/` | Telas exportadas em 2x, numeradas na ordem do fluxo, e `componentes.png` |
| `design/exemplos/` | Fotos fictícias do protótipo. Servem para previews, nunca para o app final. O `.pen` depende delas: não mova nem renomeie |
| `marca/` | Logo original, símbolo e letreiro (`escuro` vai sobre fundo claro, `claro` sobre fundo escuro). O `.pen` também depende daqui |
| `fontes/` | Quicksand (variável) e a licença OFL. Precisa ir dentro do app |
| `downly-macos.pen` | Arquivo-fonte do design, editado no pen.dev. Não edite à mão |

## Stack

Confirmada pelo usuário em 16/12/2026.

- **SwiftUI**, projeto Xcode em `app/`. O pedido é um app nativo e discreto.
- **yt-dlp** para ler links e baixar, **ffmpeg** para juntar e converter, **deno** como runtime JavaScript que o yt-dlp usa no YouTube. Os três vão **embutidos no app**, que precisa funcionar sem Homebrew e ter um jeito próprio de atualizar o yt-dlp.

Neste Mac (16/12/2026): Xcode 27.0, Swift 6.4, Apple Silicon, yt-dlp 2026.11.23, ffmpeg 8.1, deno 2.9.8, os três últimos em `/opt/homebrew/bin`.

## Cuidados técnicos

- App aberto pelo Finder não herda o PATH do terminal. Chame as ferramentas por caminho absoluto e mostre um erro claro se faltar alguma.
- Use `Process` com lista de argumentos, nunca uma string de shell. O link é entrada do usuário: aceite só URLs http(s) do YouTube, Instagram, X e Pinterest (validadas por `VideoLink`) e passe `--` antes dele.
- Progresso: `--newline` com `--progress-template` em formato próprio. Não interprete a saída feita para humanos.
- Prévia: `--dump-single-json`. Playlist: some `--flat-playlist` para listar rápido.
- As qualidades mostradas vêm dos formatos que o vídeo realmente tem. Os tamanhos podem faltar, principalmente em playlist: estime ou omita, nunca invente.
- Acima de 1080p o YouTube costuma entregar VP9 ou AV1. Confira se o arquivo abre no QuickTime antes de dar o 4K como pronto.
- Pausar: encerre o processo e retome depois com o arquivo parcial.
- O sandbox da App Store atrapalha a execução dessas ferramentas. Conte com distribuição fora da loja.
- Instagram, X e Pinterest: só posts públicos, sem conta nem cookies. Não contorne bloqueios.
- Os termos desses sites restringem downloads. O app é para uso pessoal, com conteúdo que a pessoa pode baixar.

## Ordem sugerida

Termine e teste cada etapa no app aberto antes de seguir.

1. Projeto, cores, fonte e a janela de `1-colar-link`.
2. Link → prévia real (`2-baixar-video`), com o erro de `7-link-com-problema`.
3. Baixar um vídeo com barra, pausa e cancelamento (`5-baixando`).
4. Música: formato, capa quadrada e dados editáveis (`3-baixar-musica`).
5. Playlist e fila (`4-escolher-da-playlist`).
6. Baixados, guardados entre aberturas, e "Mostrar no Finder" (`6-baixados`).
7. Modo escuro em todas as telas, teclado e VoiceOver.

## Decisões do usuário (16/12/2026)

- Ajustes: pasta padrão de vídeos e de músicas, qualidade preferida, downloads ao mesmo tempo e estado das ferramentas. A tela não foi desenhada: siga o `DESIGN.md`.
- Ícone: redesenhar o símbolo em vetor a partir da logo, como ícone provisório.
- Estados sem tela (link carregando, download pausado, sem internet, link arrastado sobre a janela): criar seguindo o `DESIGN.md`.
- Ajustes, ícone e esses estados ainda precisam da aprovação do usuário.
- 17/12/2026: além do YouTube, baixar Reels do Instagram, vídeos do X e do Pinterest.

Dúvidas novas de produto: pergunte em vez de inventar.

## Agentes de IA (MCP)

Pedido do usuário em 17/12/2026: o Claude usa o Downly pelo `downly-mcp` dentro do app, que repassa ao app aberto (como o VELO). Código em `app/DownlyMCP/` e `app/Downly/Agents/`; detalhes em `app/DownlyMCP/README.md`. Combinado: ler link, baixar e acompanhar, pausar/continuar/cancelar, ver Baixados, e o agente pode escolher a pasta (que já existe, fora da Biblioteca e de pastas ocultas). Não acrescente função que apague arquivos prontos, tire itens de Baixados ou mude Ajustes sem perguntar.

## Convenções

- Converse com o usuário e escreva a interface em português do Brasil, com acentuação correta.
- O progresso é uma barra simples. O efeito líquido foi testado e recusado.
