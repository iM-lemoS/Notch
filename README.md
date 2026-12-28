# Toca

App pequena para macOS que põe no notch os controlos do que estiver a tocar (Spotify, Música, vídeos no browser…).
Funciona em todos os ecrãs: nos que não têm notch aparece uma pílula no topo, ao centro.

- **Fechado:** capa e barrinhas animadas (e o título, nos ecrãs sem notch).
- **Rato por cima:** anterior, recuar, play/pausa, avançar, seguinte e barra de progresso. Clicar na capa abre a app de origem.
- **Ecrã inteiro num monitor sem notch:** a pílula esconde-se; encosta o rato ao topo, ao centro, para abrir.
- **Definições:** roda dentada no painel aberto, ícone ♪ na barra de menus, ou abrir o Toca outra vez.
  Dá para mudar ecrãs, abrir ao passar o rato ou ao clicar, tempos, velocidade e ressalto da animação,
  tamanho, cor e que botões aparecem.

No Spotify, avançar e recuar usa AppleScript: na primeira vez o macOS pede autorização para o Toca o controlar.

## Compilar

Só precisa das Command Line Tools (`xcode-select --install`), num Mac com Apple Silicon e macOS 14 ou mais recente.

```bash
./build.sh --install
```

## Como funciona

Desde o macOS 15.4 só processos da Apple conseguem ler o "Now Playing" do sistema. Por isso a app corre
`/usr/bin/perl`, que carrega `TocaHelper.dylib`; este usa a framework privada MediaRemote e fala com a app por stdin/stdout.
Uma atualização do macOS pode fechar este caminho e, por usar API privada, a app não pode ir para a App Store.
