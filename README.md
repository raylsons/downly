<p align="center"><img src="marca/simbolo.png" width="96" alt="Símbolo do Downly"></p>

# Downly

App de macOS para baixar vídeos e músicas do YouTube, Instagram, X e Pinterest: cole o link, veja a prévia, escolha e baixe.

<p align="center"><img src="design/telas/2-baixar-video.png" width="640" alt="Tela de prévia do Downly, com as qualidades do vídeo e o botão Baixar vídeo"></p>

A imagem acima é do protótipo, com conteúdo fictício.

## O que faz

- Vídeo nas qualidades que o link realmente tem.
- Música em M4A, MP3 ou WAV, com capa, título, artista e álbum editáveis.
- Playlists do YouTube, com escolha dos itens.
- Fila com pausa, continuação e cancelamento, e a lista do que já foi baixado.
- Modo claro e escuro, em português do Brasil.
- Uso por agentes de IA que rodam no mesmo Mac, por MCP ([detalhes](app/DownlyMCP/README.md)).

No Instagram, X e Pinterest, só posts públicos: o app não usa contas nem cookies.

## Requisitos

Mac com chip Apple e macOS 15 ou mais novo.

## Baixar

1. Baixe o `.dmg` da [versão mais recente](https://github.com/raylsons/downly/releases/latest) e arraste o Downly para Aplicativos.
2. Abra o Downly. Na primeira vez o macOS bloqueia, porque o app não é notarizado pela Apple.
3. Vá em Ajustes do Sistema → Privacidade e Segurança e clique em “Abrir Mesmo Assim”. Só é preciso fazer isso uma vez.

## Compilar

Precisa do Xcode e do [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
app/gerar-app.sh
```

O script baixa yt-dlp, ffmpeg, ffprobe e deno nas versões fixadas, confere as somas SHA-256, compila e deixa o app em `app/Entrega/Downly.app`. O app pronto não depende do Homebrew.

O mapa do código, os testes e as pendências estão em [app/README.md](app/README.md).

## Uso responsável

O Downly é para uso pessoal, com conteúdo que você tem direito de baixar. Os termos desses sites restringem downloads. O projeto não tem ligação com YouTube, Instagram, X ou Pinterest.

## Licença

O código do Downly está sob a [licença MIT](LICENSE). Os componentes de terceiros seguem as licenças deles:

yt-dlp (Unlicense), ffmpeg e ffprobe (GPLv3), deno (MIT) e a fonte Quicksand (OFL). Origem, versões e obrigações em [app/Ferramentas/LICENCAS.md](app/Ferramentas/LICENCAS.md).
