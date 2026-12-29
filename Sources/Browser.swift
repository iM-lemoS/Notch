import AppKit

/// AppleScript, run by the system's osascript so that a slow app never blocks the notch.
enum Script {
    struct Result {
        var ok: Bool, output: String, error: String
        /// macOS did not let Notch control the app.
        var notAllowed: Bool { !ok && error.hasSuffix("(-1743)") }
    }

    static func run(_ source: String, _ arguments: [String] = [], language: String = "AppleScript", done: @escaping (Result) -> Void) {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", language, "-e", source] + arguments
        p.standardOutput = out
        p.standardError = err
        p.terminationHandler = { p in
            func text(_ pipe: Pipe) -> String {
                String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let result = Result(ok: p.terminationStatus == 0, output: text(out), error: text(err))
            DispatchQueue.main.async { done(result) }
        }
        do { try p.run() } catch { done(Result(ok: false, output: "", error: error.localizedDescription)) }
    }
}

/// Plays and pauses videos in Chrome and Brave when they are not the current app for macOS.
/// Off until the user turns it on (see Guide): the browser must allow JavaScript from Apple Events.
/// The code only touches the page's video and audio elements, and only reports whether it found one.
enum Browser {
    static let supported: Set<String> = ["com.google.Chrome", "com.brave.Browser"]

    enum Outcome { case done, notFound, scriptingOff, notAllowed }

    /// Pauses what can be heard and remembers it, to resume the same thing later.
    static let pauseCode = """
    (() => {
      const on = [...document.querySelectorAll('video,audio')].filter(m => !m.paused && !m.ended && !m.muted && m.volume > 0);
      if (!on.length) return 'no';
      window.__notchPaused = on;
      on.forEach(m => m.pause());
      return 'yes';
    })()
    """

    /// Resumes what Notch paused in this tab.
    static let resumeCode = """
    (() => {
      const mine = (window.__notchPaused || []).filter(m => m.isConnected && m.paused);
      window.__notchPaused = [];
      if (!mine.length) return 'no';
      mine.forEach(m => m.play().catch(() => {}));
      return 'yes';
    })()
    """

    /// Same, or else plays the largest video already started. Only for the tab whose title is the one playing.
    static let playCode = """
    (() => {
      const area = m => m.clientWidth * m.clientHeight;
      const all = [...document.querySelectorAll('video,audio')].filter(m => m.paused && m.currentSrc);
      let go = (window.__notchPaused || []).filter(m => m.isConnected && m.paused);
      window.__notchPaused = [];
      if (!go.length) go = all.filter(m => m.currentTime > 0).sort((a, b) => area(b) - area(a)).slice(0, 1);
      if (!go.length) go = all.sort((a, b) => area(b) - area(a)).slice(0, 1);
      if (!go.length) return 'no';
      go.forEach(m => m.play().catch(() => {}));
      return 'yes';
    })()
    """

    /// Tries first the tabs whose title contains what is playing, then the others, and stops at the first that answers.
    /// Tabs that refuse scripts (settings, web store) are skipped; the errors that concern every tab are not.
    /// Addressed by process and not by name: with two copies of the browser open, macOS could pick the wrong one.
    static let script = """
    function run(argv) {
      const app = Application(Number(argv[0])), wanted = argv[1];
      for (const turn of [0, 1]) {
        for (const w of app.windows()) {
          const names = w.tabs.title();
          for (let i = 0; i < names.length; i++) {
            const hit = wanted !== '' && String(names[i]).includes(wanted);
            if (hit !== (turn === 0)) continue;
            try {
              const answer = w.tabs[i].execute({ javascript: argv[2 + turn] });
              if (typeof answer === 'string' && answer !== 'no') return answer;
            } catch (e) {
              if (e.errorNumber === 12 || e.errorNumber === -1743) throw e;
            }
          }
        }
      }
      return 'no';
    }
    """

    static func set(playing: Bool, process: pid_t, title: String, done: @escaping (Outcome) -> Void) {
        let codes = playing ? [playCode, resumeCode] : [pauseCode, pauseCode]
        Script.run(script, [String(process), title] + codes, language: "JavaScript") { done(outcome($0)) }
    }

    /// Repeats the video, or in YouTube Music the song or the list, with the page's own button.
    /// In a tab that does not have the title of what is playing, only if it is playing something.
    static func loopCode(_ mode: String?, onlyPlaying: Bool) -> String {
        """
        (() => {
          const want = '\(mode ?? "")', area = m => m.clientWidth * m.clientHeight;
          const media = [...document.querySelectorAll('video,audio')].filter(m => m.currentSrc && (!\(onlyPlaying) || (!m.paused && !m.muted && m.volume > 0)));
          if (!media.length) return 'no';
          const bar = document.querySelector('ytmusic-player-bar[repeat-mode]'), button = bar && bar.querySelector('.repeat button, .repeat');
          if (button) {
            const now = () => ({ NONE: 'off', ALL: 'all', ONE: 'one' })[bar.getAttribute('repeat-mode')];
            for (let i = 0; want && now() !== want && i < 3; i++) button.click();
            return now() ? 'list ' + now() : 'no';
          }
          const m = media.sort((a, b) => a.paused - b.paused || area(b) - area(a))[0];
          if (want) m.loop = want !== 'off';
          return 'single ' + (m.loop ? 'one' : 'off');
        })()
        """
    }

    static func loop(_ mode: String?, process: pid_t, title: String, done: @escaping (Script.Result) -> Void) {
        Script.run(script, [String(process), title, loopCode(mode, onlyPlaying: false), loopCode(mode, onlyPlaying: true)], language: "JavaScript", done: done)
    }

    /// Checks whether the browser accepts commands, without touching any page.
    static func probe(process: pid_t, done: @escaping (Outcome) -> Void) {
        Script.run(script, [String(process), "", "'no'", "'yes'"], language: "JavaScript") { done(outcome($0)) }
    }

    /// Where the option is, with the names that this browser shows: it may be in another language than Notch.
    static func menu(for app: NSRunningApplication) -> [String] {
        let languages = CFPreferencesCopyAppValue("AppleLanguages" as CFString, (app.bundleIdentifier ?? "") as CFString) as? [String]
        let available = app.bundleURL.flatMap(Bundle.init(url:))?.localizations ?? []
        return menu(language: Bundle.preferredLocalizations(from: available, forPreferences: languages).first ?? "en")
    }

    static func menu(language: String) -> [String] {
        let code = language.replacingOccurrences(of: "_", with: "-").lowercased()
        if code == "pt-br" { return ["Visualização", "Desenvolvedor", "Permitir o JavaScript do Eventos da Apple"] }
        if code.hasPrefix("pt") { return ["Visualização", "Programador", "Permitir JavaScript de eventos Apple"] }
        return ["View", "Developer", "Allow JavaScript from Apple Events"]
    }

    static func outcome(_ r: Script.Result) -> Outcome {
        if r.ok { return r.output == "yes" ? .done : .notFound }
        if r.error.hasSuffix("(12)") { return .scriptingOff } // Chromium's error for "JavaScript from Apple Events is off"
        if r.notAllowed { return .notAllowed }
        NSLog("Notch: the browser did not answer: \(r.error)")
        return .notFound
    }
}
