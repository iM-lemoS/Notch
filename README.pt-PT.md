<p align="center"><img src="docs/icon.png" width="160" alt="Ícone do Notch"></p>
<h1 align="center">Notch</h1>
<p align="center"><b>O teu Mac tem um notch. Dá-lhe que fazer.</b><br>Música, som de cada app, calendário, chamadas, ficheiros, janelas, teleponto e temporizador, em todos os ecrãs, só com um passar do rato.<br>Grátis, de código aberto, sem conta e sem período de teste.</p>
<p align="center">
  <a href="https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip"><b>⬇ Transferir para Mac</b></a>
  &nbsp;·&nbsp; <a href="docs/pt/notch.mp4">Ver o vídeo</a>
  &nbsp;·&nbsp; <a href="README.md">English</a> &nbsp;·&nbsp; <b>Português</b>
</p>
<p align="center"><a href="docs/pt/notch.mp4"><img src="docs/pt/notch.gif" width="820" alt="O vídeo do Notch: o notch muda de música, escolhe onde toca cada app, entra numa reunião, silencia o microfone, tira o fundo a uma imagem e arruma as janelas"></a></p>

## Instalar

1. [Transfere o Notch.zip](https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip) e faz duplo clique para o abrir.
2. Arrasta o **Notch** para a pasta **Aplicações** e abre-o.
3. Na primeira vez, o macOS bloqueia-o, porque a app não está assinada com uma conta paga de programador da Apple.
   Fecha o aviso, vai a **Definições do Sistema → Privacidade e segurança**, desce e clica em **Abrir na mesma**.
   Só é preciso uma vez por cada transferência.

Preferes ver o código primeiro? [Compila-o tu](#compilar-a-partir-do-código): é um só comando e o macOS não o bloqueia.

### Atualizar

Transfere-o outra vez e substitui a app, ou faz tudo de uma vez no Terminal:

```bash
pkill -x Notch; curl -L -o /tmp/Notch.zip https://github.com/iM-lemoS/Notch/releases/latest/download/Notch.zip && ditto -x -k /tmp/Notch.zip /Applications && open /Applications/Notch.app
```

As tuas definições e os ficheiros da prateleira ficam como estavam. As autorizações que deste também, a partir da versão 1.6.1.

**Requisitos:** macOS 14 ou mais recente, em Apple Silicon ou Intel. Foi testado em Apple Silicon com o macOS 27; a versão Intel ainda não foi testada num Mac Intel.

## O que faz

### Controla o que estiver a tocar

Spotify, Música, um vídeo no browser. Vê a capa, põe a tocar ou em pausa, salta uns segundos, muda de faixa ou arrasta a barra de progresso, sem saíres do que estás a fazer. Clicar na capa abre a app que está a tocar.

<img src="docs/pt/music.jpg" alt="Controlos de música abertos no notch">

Várias apps a tocar ao mesmo tempo? Aparecem juntas, no notch fechado e por baixo dos controlos quando ele abre; o botão ao lado dos controlos mostra a lista completa. Silencia ou muda o volume de cada uma em separado (macOS 14.2 ou mais recente). Cada app pode também tocar noutro sítio, como a música nas colunas e a chamada nos auscultadores. O Notch lembra-se das duas coisas para a próxima vez que essa app tocar. Põe também o Spotify e a Música a tocar ou em pausa quando quiseres. Nas outras apps, como os browsers, o macOS só deixa fazê-lo enquanto são a fonte principal, normalmente a última que começou a tocar; nos outros casos, o botão abre a app. O Chrome e o Brave não têm este limite: na primeira vez que usas o botão deles, um guia curto ajuda-te a ligar o que for preciso.

<img src="docs/pt/sources.jpg" alt="Três apps a tocar, cada uma com o seu volume; a música toca na sala">

### Mostra o teu calendário

O mês completo, com um ponto por cada calendário que tenha algo nesse dia; escolhe um dia para ver os eventos. Dez minutos antes de um evento, o notch fechado começa a contar o tempo, e os eventos com link do Meet, Zoom, Teams ou Webex têm um botão Entrar. Usa os calendários que já tens no Mac, incluindo iCloud, Google e Outlook, e só os lê. O mês funciona sem nenhuma autorização.

<img src="docs/pt/calendar.jpg" alt="O mês e os eventos do dia, um deles com o botão Entrar">

### Avisa quando o microfone está ligado

Quando uma app começa a usar o microfone, o notch fechado mostra isso e há quanto tempo. Silencias com um clique: o ícone fica vermelho e não sai dali até voltares a ligá-lo, mesmo que mudes de microfone a meio. No fim da chamada, o microfone volta a ficar como estava. Se a chamada estiver no calendário, vês também o nome dela e quanto falta para acabar.

<img src="docs/pt/microphone.jpg" alt="O microfone silenciado no notch durante uma chamada">

### Guarda os ficheiros à mão

Arrasta ficheiros para o notch e ele abre-se. Guarda-os ali ou larga-os diretamente no AirDrop. Mais tarde, arrasta-os para fora ou envia-os por AirDrop, Mensagens ou Mail. O Notch só guarda a localização dos ficheiros: nunca os copia, move nem apaga.

Clica com o botão direito num ficheiro para as pequenas tarefas que costumam precisar de outra app:

- **Imagens:** converter para JPG, PNG, HEIC ou PDF, reduzir o tamanho, tirar o fundo, copiar o texto que têm
- **PDF:** juntar vários, também com imagens, ou copiar o texto, mesmo de páginas digitalizadas
- **Qualquer ficheiro:** comprimir em ZIP, copiar o caminho, mostrar no Finder

Com ⌘ + clique escolhes vários, e o PDF segue a ordem por que os escolheste. O original nunca muda: o resultado é um ficheiro novo ao lado dele, pronto a arrastar. É tudo feito no teu Mac.

<img src="docs/pt/files.jpg" alt="Três imagens escolhidas na prateleira e o menu com Juntar num PDF">

### Pequenas ferramentas, sempre ali

Um temporizador que continua a contar no notch fechado, volume, saída de som, um botão para o ecrã não adormecer e avisos do carregador e de bateria fraca.

<img src="docs/pt/tools.jpg" alt="Temporizador, volume e manter acordado no notch">

### Arruma as tuas janelas

Arrasta uma janela até ao notch e ele abre com oito maneiras de dividir o ecrã: metades, terços, quartos e mais. Um vidro no ecrã mostra onde a janela vai ficar; larga-a e já está. A seguir, o Notch sugere as tuas outras janelas para o espaço que sobra. Se arrastares uma janela para fora, volta ao tamanho que tinha. Nas definições escolhes as divisões que queres e o espaço entre janelas.

<img src="docs/pt/windows.jpg" alt="As divisões no notch, com a metade esquerda escolhida">

### Um teleponto por baixo da câmara

Cola um texto, ou arrasta um ficheiro `.txt` ou `.md`, e ele vai subindo mesmo por baixo da câmara, para leres a olhar quase para ela. Escolhes a velocidade, o tamanho e a largura. Passa o rato por cima para fazer pausa e desliza com dois dedos para andar para trás ou para a frente. Ou desliga o andamento automático e faz tu o scroll do texto. Se partilhares o ecrã inteiro, os outros podem ver o texto: partilha só uma janela.

<img src="docs/pt/prompter.jpg" alt="Um texto a subir mesmo por baixo da câmara">

### Dá-te o que acabou de chegar

Fazes uma captura de ecrã ou acaba um download, e o notch fechado mostra-o durante uns segundos. Abres e o ficheiro está lá, pronto a arrastar, enviar por AirDrop ou guardar na prateleira. Os últimos cinco ficam durante uma hora. O ficheiro nunca sai da pasta dele. Vem desligado; liga-se no separador Ficheiros.

<img src="docs/pt/recent.jpg" alt="A última captura de ecrã no notch, pronta a arrastar">

### Funciona em todos os ecrãs

Os ecrãs sem notch recebem uma pequena pílula no topo, ao centro, com tudo o que o notch tem. Escolhe em que ecrãs aparece.

<img src="docs/pt/screens.jpg" alt="Um portátil e dois ecrãs externos, todos com o Notch">

### Fica ao teu gosto

Cinco temas, cinco fundos, incluindo Liquid Glass (o vidro nativo do macOS 26; nas versões anteriores, o mais parecido que há), cor de destaque, forma da capa, estilo das barrinhas, tamanhos e cantos. Abre ao passar o rato ou ao clicar, com os tempos, a velocidade e o ressalto que escolheres. Desliza com dois dedos para mudar de separador ou de faixa. Em português e inglês.

<img src="docs/pt/themes.jpg" alt="Os temas Brilho, Capa, Disco e Sóbrio">

Abre as definições na roda dentada do notch aberto, no ícone ♪ da barra de menus, ou abrindo o Notch outra vez.

## Privacidade e permissões

O Notch não faz ligações à internet por si nem recolhe nada. As definições e a lista de ficheiros ficam no teu Mac.

| O macOS pode pedir | Para quê | Se recusares |
| --- | --- | --- |
| Controlar o Spotify ou a Música | O Spotify ignora o comando do sistema para saltar na música, e o macOS só passa o play e a pausa à fonte principal, por isso o Notch usa AppleScript | Saltar e a barra de progresso não funcionam no Spotify, nem o play e a pausa na lista de fontes; o resto funciona |
| Controlar o Chrome ou o Brave | Pôr os vídeos deles a tocar ou em pausa com outra app a tocar. Só pede quando usas o botão deles pela primeira vez. O Notch guia-te depois para ligares Visualização → Programador → Permitir JavaScript de eventos Apple no browser. Com isso ligado, qualquer app que autorizes a controlar o browser pode ler e alterar as páginas onde tens sessão iniciada; o Notch só mexe no vídeo e no áudio | Só dá para pôr vídeos do browser a tocar ou em pausa enquanto ele for a fonte principal |
| Gravação do áudio do sistema | O macOS não tem volume por app, por isso o Notch silencia a app e volta a tocar o som dela com o volume que escolheste. Só pede quando mudas o volume ou a saída de uma app pela primeira vez; nada é guardado | Não dá para mudar o volume de cada app; o resto funciona |
| Acesso total aos calendários | Mostrar os teus eventos e avisar antes de começarem. O macOS não tem uma opção só de leitura; o Notch nunca cria nem altera eventos. Só pede quando clicas em "Mostrar os meus eventos" | O calendário mostra o mês, sem eventos nem avisos |
| Acessibilidade | Mover e redimensionar as janelas que arrastas para o notch e ler os títulos delas, para as sugerir para o resto do ecrã. O macOS usa a mesma autorização para controlar o Mac; o Notch não a usa para mais nada. Só pede quando largas uma janela no notch pela primeira vez | As janelas ficam onde as deixares; o resto funciona |
| Acesso a uma pasta | Mostrar a pré-visualização dos ficheiros da prateleira, guardar os que crias a partir deles e, se ligares essa opção, as capturas e os downloads novos. O Notch só vê os nomes do que chega | Vês um ícone genérico, e não aparecem ficheiros novos dessa pasta |

## Convém saber

- **Depende de uma API privada do macOS.** Desde o macOS 15.4, só os processos da Apple conseguem ler o que está a tocar. O Notch corre o `/usr/bin/perl` do sistema com um pequeno helper que o lê. Uma atualização do macOS pode estragar isto, e por esta razão a app não pode estar na App Store.
- O macOS também pode encher o ecrã com uma janela arrastada para o topo. Para ficar só o Notch, desliga "Arrastar janelas para a barra de menus para que preencham o ecrã" em Definições do Sistema → Secretária e Dock. Algumas janelas têm um tamanho fixo ou mínimo e não enchem a divisão.
- O aviso de volume não substitui o indicador do macOS.
- Silenciar o microfone no notch tira-lhe o som no Mac, em todas as apps. A app da chamada não sabe disso, por isso os outros continuam a ver-te como ligado; se também silenciares na app, tens de o ligar nos dois sítios. O Notch nunca ouve o microfone.
- Anterior/seguinte e saltar dependem do que cada app ou site permite.
- Enquanto uma app tem um volume ou uma saída próprios, o macOS pode indicar que o Notch está a gravar o áudio do sistema. A 100% e na mesma saída que o Mac, o Notch não mexe no som, e ao sair todas as apps voltam ao volume normal.
- Para desinstalar, sai do Notch e move-o para o Lixo. Se ligaste "Abrir ao iniciar sessão", desliga primeiro essa opção.

## Compilar a partir do código

Precisas das Command Line Tools do Xcode (`xcode-select --install`). O Xcode completo não é necessário.

```bash
git clone https://github.com/iM-lemoS/Notch.git && cd Notch && ./build.sh --install
```

A app das Releases é sempre assinada com a mesma chave, por isso o macOS mantém as autorizações quando atualizas. Essa chave não está neste repositório: uma app compilada por ti tem uma assinatura nova de cada vez, e o macOS volta a perguntar.

| Ficheiro | O que é |
| --- | --- |
| `Sources/main.swift` | App, janelas, rato e arrastar |
| `Sources/NotchView.swift` | A interface do notch e as animações |
| `Sources/Shelf.swift`, `Sources/Tools.swift` | Ficheiros; temporizador, som, bateria e manter acordado |
| `Sources/FileActions.swift`, `Sources/FileTools.swift` | O que se pode fazer com os ficheiros; como se faz cada tarefa |
| `Sources/Media.swift`, `Helper/NotchHelper.m` | Ler e controlar o que está a tocar |
| `Sources/Mixer.swift`, `Sources/Browser.swift` | As apps que estão a tocar e o volume de cada uma; vídeos no browser |
| `Sources/Agenda.swift`, `Sources/CalendarPanel.swift` | Leitura dos eventos e avisos; o separador do calendário |
| `Sources/Microphone.swift` | Microfone em uso, e silenciá-lo |
| `Sources/Arrivals.swift` | Capturas e downloads novos |
| `Sources/Style.swift`, `Sources/Glass.swift` | O visual das janelas; o vidro |
| `Sources/Windows.swift`, `Sources/WindowPicker.swift` | Mover janelas e segui-las enquanto são arrastadas; as divisões, no notch e no ecrã |
| `Sources/Prompter.swift` | O teleponto e a janela do texto dele |
| `Sources/Guide.swift` | O guia para o que o macOS ou o browser precisam |
| `Sources/Settings.swift`, `Sources/Language.swift` | Definições; textos nas duas línguas |

Contribuições são bem-vindas: vê o [CONTRIBUTING.md](CONTRIBUTING.md#português).

## Licença

[MIT](LICENSE). O Notch é um projeto independente, sem ligação à Apple, ao Spotify nem a qualquer outra app aqui referida.

O ícone foi criado com IA para este projeto. O vídeo, a música e as imagens dele foram feitos com código e mostram a interface da app desenhada com as medidas dela; as músicas, capas, eventos e ficheiros são inventados.
