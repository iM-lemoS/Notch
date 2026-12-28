# Contributing

**English** · [Português](#português)

- **Bugs:** open an issue with your macOS version, Mac model, the app that was playing, and what you expected to happen.
- **Ideas:** open an issue before writing a large change, so we can agree on it first.
- **Code:** fork, make a branch, run `./build.sh --install`, try it, and open a pull request.

A few rules keep the project simple:

- It must build with the Command Line Tools only. Use `@LocalState` instead of `@State` (`NotchView.swift` explains why).
- No dependencies, network access or data collection.
- Write every visible text in both languages: `L("português", "English")`.
- New options go in `Prefs`, with a default value, and in `SettingsView`.
- Check both a display with a notch and one without.
- Only contribute code, icons and designs that you made or have the right to share.

## Português

- **Erros:** abre uma issue com a versão do macOS, o modelo do Mac, a app que estava a tocar e o que esperavas que acontecesse.
- **Ideias:** abre uma issue antes de escreveres uma alteração grande, para combinarmos primeiro.
- **Código:** faz fork, cria um ramo, corre `./build.sh --install`, experimenta e abre um pull request.

Algumas regras mantêm o projeto simples:

- Tem de compilar só com as Command Line Tools. Usa `@LocalState` em vez de `@State` (o `NotchView.swift` explica porquê).
- Sem dependências, acesso à internet nem recolha de dados.
- Escreve todos os textos visíveis nas duas línguas: `L("português", "English")`.
- As opções novas vão para `Prefs`, com um valor de origem, e para `SettingsView`.
- Verifica num ecrã com notch e num sem notch.
- Contribui só com código, ícones e design feitos por ti ou que tenhas o direito de partilhar.
