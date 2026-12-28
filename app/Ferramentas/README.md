# Ferramentas embutidas

O Downly leva dentro do app o yt-dlp, o deno, o ffmpeg e o ffprobe, todos arm64 e sem depender do Homebrew. Origem, versões e licenças: `LICENCAS.md`.

| Arquivo | Para quê |
| --- | --- |
| `manifesto.tsv` | Versões fixadas: nome, versão, arquivo, URL, SHA-256 e URL da soma publicada (colunas separadas por TAB) |
| `preparar.sh` | Baixa, confere, extrai, reduz para arm64 e testa. Resultado em `bin/` |
| `assinar.sh` | Fase de build do Xcode: copia `bin/` para o bundle e assina cada executável e biblioteca |
| `entitlements/` | Entitlements de cada ferramenta (só as que precisam) |
| `testar-assinatura.sh` | Monta um app falso, roda o `assinar.sh` nele e confere que tudo assina e funciona |
| `bin/`, `.cache/` | Gerados; ficam fora do controle de versão (`.gitignore`) |

## Preparar

```sh
app/Ferramentas/preparar.sh            # usa o que já está em .cache/
app/Ferramentas/preparar.sh --sem-cache
```

Pode rodar quantas vezes quiser. Para cada ferramenta, o script:

1. baixa numa pasta vazia e própria, só por HTTPS;
2. confere o SHA-256 contra a soma fixada no manifesto **e** contra a soma publicada pela fonte (para se a soma não bater);
3. extrai, refaz os links simbólicos do `Python.framework` do yt-dlp, tira atributos estendidos, reduz para arm64 (`lipo -thin`) e assina ad hoc;
4. confere com `otool -L` que todos os Mach-O só dependem de `/usr/lib`, `/System` ou de arquivos da própria pasta;
5. roda cada ferramenta com `env -i` (PATH só do sistema) e confere no ffmpeg os codificadores `hevc_videotoolbox`, `h264_videotoolbox`, `aac_at`, `libmp3lame` e os decodificadores `libdav1d`, `vp9`, `h264`, `opus`, `aac`;
6. grava `bin/VERSOES.tsv` e troca `bin/` de uma vez só.

Para atualizar uma versão, troque a linha no `manifesto.tsv` (versão, URL e SHA-256 conferido na fonte) e rode de novo.

Tamanho em `bin/` hoje: **255 MB** (deno 80 MB, ffmpeg 64 MB, ffprobe 64 MB, yt-dlp 47 MB). O ffmpeg e o ffprobe são grandes porque são estáticos.

## No bundle

```
Downly.app/Contents/
  Helpers/ffmpeg
  Helpers/ffprobe
  Helpers/deno
  Resources/yt-dlp/yt-dlp_macos         executável
  Resources/yt-dlp/_internal/           Python.framework, .so, .dylib e dados
  Resources/ferramentas-versoes.tsv
```

O yt-dlp fica em `Resources` porque a pasta mistura código e dados (`base_library.zip`, certificados): em `Helpers` o `codesign` do app recusa os dados como "code object is not signed at all". O `ToolPaths.embedded(in:)` do DownlyCore já procura nesses lugares.

## Assinatura e entitlements

O `assinar.sh` assina de dentro para fora, sempre com `--options runtime` (hardened runtime):

1. cada `.so` e `.dylib` do yt-dlp;
2. o `Python.framework` pela versão (`Versions/<x>`);
3. `yt-dlp_macos` com `entitlements/yt-dlp.entitlements`;
4. `deno` com `entitlements/deno.entitlements`;
5. `ffmpeg` e `ffprobe` sem entitlements.

| Ferramenta | Entitlement | Por quê |
| --- | --- | --- |
| deno | `com.apple.security.cs.allow-jit` | O V8 precisa de JIT; sem ele o deno trava ao rodar o script do YouTube |
| yt-dlp | `com.apple.security.cs.disable-library-validation` | O PyInstaller carrega as bibliotecas do `_internal` com `dlopen`; na assinatura ad hoc elas não têm Team ID e o runtime recusa ("different Team IDs") |
| ffmpeg, ffprobe | nenhum | Estáticos, sem JIT |

A identidade vem do Xcode (`EXPANDED_CODE_SIGN_IDENTITY`); vazia ou `CODE_SIGNING_ALLOWED=NO` vira ad hoc (`-`). Em `Release` com identidade real o script acrescenta `--timestamp`, exigido pela notarização. A assinatura do próprio Downly.app é feita depois pelo Xcode, que sela tudo o que o script copiou.

## Ligar no XcodeGen

No alvo `Downly` do `app/project.yml` (arquivo de outra fase; este é o trecho a acrescentar):

```yaml
targets:
  Downly:
    # ...
    settings:
      base:
        # O script escreve dentro do .app; com o sandbox de scripts ligado o Xcode bloqueia.
        ENABLE_USER_SCRIPT_SANDBOXING: NO
    postBuildScripts:
      - name: Ferramentas embutidas
        script: '"$SRCROOT/Ferramentas/assinar.sh"'
        basedOnDependencyAnalysis: false
```

`$SRCROOT` é `app/`, onde fica o `project.yml`. O script para o build com `error:` se `bin/` não existir; nesse caso rode `preparar.sh` antes. Depois de mudar o `project.yml`, gere o projeto de novo com `xcodegen generate --spec project.yml`.

Fora do Xcode, para um app já montado:

```sh
app/Ferramentas/assinar.sh --app /caminho/Downly.app --identidade -
```

## Testar a assinatura

```sh
app/Ferramentas/testar-assinatura.sh
```

Monta `Falso.app` numa pasta temporária (um executável compilado com `clang`), roda o `assinar.sh` com identidade ad hoc, assina o app por fora e confere: `codesign --verify --deep --strict`, hardened runtime e entitlements de cada ferramenta, `deno eval`, `yt-dlp --version`, os alvos de `--impersonate` do curl_cffi, uma codificação curta com `hevc_videotoolbox` e o `ffprobe` do resultado. Termina com "OK: bundle de teste assinado e ferramentas funcionando."

Não foi testado com Developer ID nem com notarização: falta um certificado neste Mac.

## Atualização própria do yt-dlp

O YouTube muda com frequência e o yt-dlp acompanha. O app nunca altera o bundle; a atualização mora em `~/Library/Application Support/Downly/yt-dlp/`:

```
yt-dlp/
  versoes/2026.12.20/yt-dlp_macos     cada versão instalada (yt-dlp_macos + _internal/)
  manifestos/2026.12.20.json          manifesto da versão: soma de cada arquivo, links e pastas
  atual -> versoes/2026.12.20         link trocado de forma atômica (rename), sempre depois do manifesto
```

O `YtDlpUpdater` do DownlyCore consulta o último release no GitHub, baixa o `yt-dlp_macos.zip` numa pasta temporária vazia e confere o SHA-256 com o `SHA2-256SUMS` do mesmo release. Antes de executar qualquer coisa, extrai e grava o **manifesto** da versão; só então roda `--version` e troca o link `atual`. Guarda a versão ativa e a anterior (com os manifestos) e apaga as outras.

**Manifesto** (`YtDlpManifest`, formato 1): JSON com a versão, a soma SHA-256, o tamanho e o bit de execução de cada arquivo da pasta, os links simbólicos internos (destino relativo, sempre dentro da pasta) e as pastas. O `ToolLocator` só considera a versão atualizada, e só a executa, se:

- `atual` for o link criado pela atualização (`versoes/<versão>`), e `yt-dlp/`, `versoes/` e `manifestos/` forem pastas de verdade, não links;
- o manifesto existir, for um arquivo comum e for da mesma versão;
- a pasta bater exatamente com ele: nenhum arquivo a mais, a menos ou com soma diferente, nenhum link que saia da pasta, nada que não seja arquivo, pasta ou link;
- o `--version` responder a versão do manifesto e ela for mais nova que a embutida.

Qualquer falha faz a embutida, que é a reserva, assumir; em Ajustes a atualizada aparece como "sem funcionar" e não é executada nem para perguntar a versão. Para não somar os 47 MB a cada link, a conferência completa fica guardada junto com uma "impressão" barata da pasta e do manifesto (`lstat` de cada item: inode, tamanho, permissão, data de modificação e de alteração); qualquer mudança refaz a soma de tudo. Instalações feitas antes do manifesto não têm um: a embutida assume até a próxima atualização.

Isso fecha o caso da revisão 5B (defeito 4: um executável plantado em `atual/` que dizia ter versão maior virava o yt-dlp em uso). **Limite**: um programa com as mesmas permissões do usuário pode reescrever a pasta e o manifesto juntos, porque os dois ficam num lugar que o usuário escreve; a soma do `SHA2-256SUMS` também vem do mesmo release do arquivo (a assinatura `SHA2-256SUMS.sig` não é conferida, defeito 10 da revisão, ainda aberto). Detalhes e a proposta para fechar (soma do manifesto no Keychain, com Developer ID): `DownlyCore/README.md`, seção da atualização do yt-dlp.

O binário oficial vem com assinatura ad hoc, sem hardened runtime, e roda como processo próprio: a assinatura do Downly não se aplica a ele. O app não tem sandbox e baixa o arquivo sem o atributo de quarentena, então o Gatekeeper não o bloqueia.
