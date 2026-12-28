<p align="center"><img src="docs/icon.png" width="160" alt="Ícone do Notch"></p>
<h1 align="center">Notch</h1>
<p align="center"><b>O teu Mac tem um notch. Dá-lhe que fazer.</b><br>Controlos de música, ficheiros com AirDrop, temporizador e mais, em todos os ecrãs, só com um passar do rato.<br>Grátis, de código aberto, sem conta e sem período de teste.</p>
<p align="center">
  <a href="https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip"><b>⬇ Transferir para Mac</b></a>
  &nbsp;·&nbsp; <a href="docs/pt/notch.mp4">Ver o vídeo</a>
  &nbsp;·&nbsp; <a href="README.md">English</a> &nbsp;·&nbsp; <b>Português</b>
</p>
<p align="center"><a href="docs/pt/notch.mp4"><img src="docs/pt/notch.gif" width="820" alt="O vídeo do Notch: o notch abre e mostra controlos de música, ficheiros, temporizador e temas"></a></p>

## Instalar

1. [Transfere o Notch.zip](https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip) e faz duplo clique para o abrir.
2. Arrasta o **Notch** para a pasta **Aplicações** e abre-o.
3. Na primeira vez, o macOS bloqueia-o, porque a app não está assinada com uma conta paga de programador da Apple.
   Fecha o aviso, vai a **Definições do Sistema → Privacidade e segurança**, desce e clica em **Abrir na mesma**.
   Só é preciso uma vez por cada transferência.

Preferes ver o código primeiro? [Compila-o tu](#compilar-a-partir-do-código): é um só comando e o macOS não o bloqueia.

**Requisitos:** macOS 14 ou mais recente, em Apple Silicon ou Intel. Foi testado em Apple Silicon com o macOS 27; a versão Intel ainda não foi testada num Mac Intel.

## O que faz

### Controla o que estiver a tocar

Spotify, Música, um vídeo no browser. Vê a capa, põe a tocar ou em pausa, salta uns segundos, muda de faixa ou arrasta a barra de progresso, sem saíres do que estás a fazer. Clicar na capa abre a app que está a tocar.

<img src="docs/pt/music.jpg" alt="Controlos de música abertos no notch">

### Guarda os ficheiros à mão

Arrasta ficheiros para o notch e ele abre-se. Guarda-os ali ou larga-os diretamente no AirDrop. Mais tarde, arrasta-os para fora ou envia-os por AirDrop, Mensagens ou Mail. O Notch só guarda a localização dos ficheiros: nunca os copia, move nem apaga.

<img src="docs/pt/files.jpg" alt="Quatro ficheiros guardados, ao lado dos botões AirDrop, Mensagens e Mail">

### Pequenas ferramentas, sempre ali

Um temporizador que continua a contar no notch fechado, volume, saída de som, um botão para o ecrã não adormecer e avisos do carregador e de bateria fraca.

<img src="docs/pt/tools.jpg" alt="Temporizador, volume e manter acordado no notch">

### Funciona em todos os ecrãs

Os ecrãs sem notch recebem uma pequena pílula no topo, ao centro, com tudo o que o notch tem. Escolhe em que ecrãs aparece.

<img src="docs/pt/screens.jpg" alt="Um portátil e dois ecrãs externos, todos com o Notch">

### Fica ao teu gosto

Quatro temas, quatro fundos, cor de destaque, forma da capa, estilo das barrinhas, tamanhos e cantos. Abre ao passar o rato ou ao clicar, com os tempos, a velocidade e o ressalto que escolheres. Desliza com dois dedos para mudar de separador ou de faixa. Em português e inglês.

<img src="docs/pt/themes.jpg" alt="Os temas Capa, Disco, Sóbrio e Brilho">

Abre as definições na roda dentada do notch aberto, no ícone ♪ da barra de menus, ou abrindo o Notch outra vez.

## Privacidade e permissões

O Notch não faz ligações à internet por si nem recolhe nada. As definições e a lista de ficheiros ficam no teu Mac.

| O macOS pode pedir | Para quê | Se recusares |
| --- | --- | --- |
| Controlar o Spotify | O Spotify ignora o comando do sistema para saltar na música, por isso o Notch usa AppleScript | Saltar e a barra de progresso não funcionam no Spotify; o resto funciona |
| Acesso a uma pasta | Mostrar a pré-visualização dos ficheiros que lá deixaste | Vês um ícone genérico |

## Convém saber

- **Depende de uma API privada do macOS.** Desde o macOS 15.4, só os processos da Apple conseguem ler o que está a tocar. O Notch corre o `/usr/bin/perl` do sistema com um pequeno helper que o lê. Uma atualização do macOS pode estragar isto, e por esta razão a app não pode estar na App Store.
- O aviso de volume não substitui o indicador do macOS.
- Anterior/seguinte e saltar dependem do que cada app ou site permite.
- Para desinstalar, sai do Notch e move-o para o Lixo. Se ligaste "Abrir ao iniciar sessão", desliga primeiro essa opção.

## Compilar a partir do código

Precisas das Command Line Tools do Xcode (`xcode-select --install`). O Xcode completo não é necessário.

```bash
git clone https://github.com/iM-lemoS/Notch.git && cd Notch && ./build.sh --install
```

| Ficheiro | O que é |
| --- | --- |
| `Sources/main.swift` | App, janelas, rato e arrastar |
| `Sources/NotchView.swift` | A interface do notch e as animações |
| `Sources/Shelf.swift`, `Sources/Tools.swift` | Ficheiros; temporizador, som, bateria e manter acordado |
| `Sources/Media.swift`, `Helper/NotchHelper.m` | Ler e controlar o que está a tocar |
| `Sources/Settings.swift`, `Sources/Language.swift` | Definições; textos nas duas línguas |

Contribuições são bem-vindas: vê o [CONTRIBUTING.md](CONTRIBUTING.md#português).

## Licença

[MIT](LICENSE). O Notch é um projeto independente, sem ligação à Apple, ao Spotify nem a qualquer outra app aqui referida.

O ícone e as imagens do vídeo e dos screenshots foram criados com IA para este projeto; as músicas, capas e ficheiros que aparecem são inventados.
