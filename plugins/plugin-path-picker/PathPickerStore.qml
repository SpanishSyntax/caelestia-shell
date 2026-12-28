pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Caelestia.Config
import Caelestia.Plugins
import qs.services
import qs.utils

// Shared zoxide + fd path index, custom CLI menu runner, global shortcuts, and IPC target
// (`qs -c caelestia ipc call pathpicker ...`) for the Path Picker launcher providers.
Scope {
    id: root

    required property SettingsObject settings

    readonly property string owner: "spanishsyntax/pathpicker"
    readonly property string editAction: String(root.settings?.editAction ?? "edit").trim() || "edit"
    readonly property string termAction: String(root.settings?.termAction ?? "term").trim() || "term"
    readonly property string pickAction: String(root.settings?.pickAction ?? "pick").trim() || "pick"
    readonly property string customAction: String(root.settings?.customAction ?? "custom").trim() || "custom"
    readonly property int maxDepth: Math.max(2, Math.min(10, Number(root.settings?.maxDepth) || 6))

    readonly property var defaultExcludes: [".git", "node_modules", ".cache", ".local", ".cargo", ".npm", ".mozilla", ".nix-profile", "target", "result", ".venv", "__pycache__", ".direnv", ".devenv", ".stversions"]

    property int revision: 0
    property var zoxideEntries: []
    property var baseEntries: []
    property var specFileEntries: []
    property var fdEntries: []
    property double lastBaseRefresh: 0
    property double lastZoxideRefresh: 0

    property var activePickSpec: null
    property string activeFdKey: ""
    property string pendingFdQuery: ""
    property string pendingFdFilter: "all"
    property var pendingFdExts: []

    property var activeCustomSpec: null
    property var customItems: []
    property string lastCustomQuery: ""
    property string pendingCustomQuery: ""
    property string lastOpenedKey: ""

    function shellQuote(str: string): string {
        return "'" + String(str).replace(/'/g, "'\\''") + "'";
    }

    function parentDir(path: string): string {
        const clean = path.length > 1 ? path.replace(/\/+$/, "") : path;
        const idx = clean.lastIndexOf("/");
        return idx > 0 ? clean.slice(0, idx) : "/";
    }

    function iconFor(name: string, isDir: bool): string {
        if (isDir)
            return "folder";

        const dot = name.lastIndexOf(".");
        const ext = dot >= 0 ? name.slice(dot + 1).toLowerCase() : "";
        switch (ext) {
        case "nix":
        case "lua":
        case "qml":
        case "rs":
        case "py":
        case "js":
        case "ts":
        case "tsx":
        case "jsx":
        case "c":
        case "h":
        case "cpp":
        case "hpp":
        case "go":
        case "java":
        case "sh":
        case "zsh":
        case "fish":
        case "bash":
        case "css":
        case "html":
        case "sql":
            return "code";
        case "json":
        case "toml":
        case "yaml":
        case "yml":
        case "xml":
        case "ini":
        case "conf":
        case "kdl":
            return "data_object";
        case "md":
        case "typ":
        case "tex":
        case "txt":
        case "org":
        case "rst":
            return "article";
        case "png":
        case "jpg":
        case "jpeg":
        case "webp":
        case "svg":
        case "gif":
            return "image";
        case "pdf":
            return "picture_as_pdf";
        default:
            return "description";
        }
    }

    function makeEntry(rawPath: string, isDir: bool, isZoxide: bool, zoxideRank: int): var {
        const clean = rawPath.length > 1 ? rawPath.replace(/\/+$/, "") : rawPath;
        const idx = clean.lastIndexOf("/");
        const name = idx >= 0 ? (clean.slice(idx + 1) || "/") : clean;
        const displayPath = Paths.shortenHome(clean);
        const parentDisplay = Paths.shortenHome(parentDir(clean));

        return {
            path: clean,
            name: name,
            nameLower: name.toLowerCase(),
            displayPath: displayPath,
            pathLower: displayPath.toLowerCase(),
            parentDisplay: parentDisplay,
            isDir: isDir,
            isZoxide: isZoxide,
            zoxideRank: zoxideRank,
            icon: iconFor(name, isDir)
        };
    }

    function escapeRegex(str: string): string {
        return str.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    }

    function extFlagsFor(exts: var): string {
        if (!exts || exts.length === 0)
            return "";
        return exts.map(e => `-e '${e}'`).join(" ");
    }

    function parseFilterSpec(mode: string): var {
        if (mode === "term")
            return {
                filter: "dirs",
                exts: []
            };

        if (mode === "pick" && activePickSpec && activePickSpec.filter) {
            const raw = String(activePickSpec.filter).trim();
            if (raw.startsWith("ext:")) {
                const exts = raw.slice(4).split(",").map(e => e.trim().replace(/^\./, "")).filter(e => /^[A-Za-z0-9_+-]+$/.test(e));
                return {
                    filter: "files",
                    exts: exts
                };
            }
            if (raw === "dirs" || raw === "files" || raw === "all")
                return {
                    filter: raw,
                    exts: []
                };
        }

        return {
            filter: "all",
            exts: []
        };
    }

    function parseSearch(rawQuery: string, mode: string): var {
        let text = String(rawQuery ?? "").trim();
        const baseSpec = parseFilterSpec(mode);
        let filter = baseSpec.filter;
        const exts = baseSpec.exts;
        const sp = GlobalConfig.launcher.specialPrefix;

        if (filter === "all") {
            if (text.startsWith(`${sp}f `)) {
                filter = "files";
                text = text.slice(`${sp}f `.length).trim();
            } else if (text.startsWith(`${sp}d `)) {
                filter = "dirs";
                text = text.slice(`${sp}d `.length).trim();
            }
        }

        return {
            query: text,
            filter: filter,
            exts: exts
        };
    }

    // Pure-QML subsequence & word-boundary scorer (avoids external .js files so hot-reload works cleanly).
    function fuzzyScore(needleLower: string, haystackLower: string): real {
        if (!needleLower)
            return 1;
        if (!haystackLower)
            return 0;

        if (haystackLower === needleLower)
            return 1;

        const exactIdx = haystackLower.indexOf(needleLower);
        if (exactIdx === 0)
            return 0.96 - Math.min(0.15, (haystackLower.length - needleLower.length) * 0.004);
        if (exactIdx > 0) {
            const prev = haystackLower.charAt(exactIdx - 1);
            const boundary = prev === "/" || prev === "-" || prev === "_" || prev === "." || prev === " ";
            return (boundary ? 0.88 : 0.76) - Math.min(0.15, exactIdx * 0.004);
        }

        let qi = 0;
        let score = 0;
        let consecutive = 0;
        let lastMatch = -2;
        for (let i = 0; i < haystackLower.length && qi < needleLower.length; i++) {
            if (haystackLower.charAt(i) === needleLower.charAt(qi)) {
                const prev = i > 0 ? haystackLower.charAt(i - 1) : "/";
                const boundary = i === 0 || prev === "/" || prev === "-" || prev === "_" || prev === "." || prev === " ";
                consecutive = (i === lastMatch + 1) ? consecutive + 1 : 0;
                score += 1 + (boundary ? 0.65 : 0) + Math.min(0.8, consecutive * 0.25);
                lastMatch = i;
                qi++;
            }
        }

        if (qi < needleLower.length)
            return 0;

        const maxPossible = needleLower.length * 2.1;
        const density = needleLower.length / Math.max(needleLower.length, haystackLower.length);
        return Math.min(0.74, (score / maxPossible) * 0.62 + density * 0.14);
    }

    function scoreEntry(needleLower: string, tokens: var, entry: var): real {
        if (tokens.length > 1) {
            let total = 0;
            for (let i = 0; i < tokens.length; i++) {
                const tok = tokens[i];
                const s = Math.max(fuzzyScore(tok, entry.nameLower), fuzzyScore(tok, entry.pathLower) * 0.88);
                if (s <= 0)
                    return 0;
                total += s;
            }
            const avg = total / tokens.length;
            const zBoost = entry.isZoxide ? Math.max(0, 0.08 - entry.zoxideRank * 0.002) : 0;
            const dBoost = entry.isDir ? 0.02 : 0;
            return Math.min(1, avg * 0.9 + zBoost + dBoost);
        }

        const base = Math.max(fuzzyScore(needleLower, entry.nameLower), fuzzyScore(needleLower, entry.pathLower) * 0.85);
        if (base <= 0)
            return 0;
        const zoxideBoost = entry.isZoxide ? Math.max(0, 0.08 - entry.zoxideRank * 0.002) : 0;
        const dirBoost = entry.isDir ? 0.02 : 0;
        return Math.min(1, base * 0.9 + zoxideBoost + dirBoost);
    }

    function buildFdScript(filter: string, exts: var): string {
        const excludes = defaultExcludes.map(e => `--exclude '${e}'`).join(" ");
        const extFlags = extFlagsFor(exts);
        let typeFlags = "--type d --type f";
        if (filter === "dirs")
            typeFlags = "--type d";
        else if (filter === "files")
            typeFlags = "--type f";

        return `
            args=(--hidden --ignore-case --full-path --max-depth ${root.maxDepth} --max-results 45 --color never ${typeFlags} ${extFlags} ${excludes})
            if [ -f "$HOME/.config/frost/global_ignores" ]; then
                args+=(--ignore-file "$HOME/.config/frost/global_ignores")
            fi
            while IFS= read -r p; do
                [ -z "$p" ] && continue
                if [ -d "$p" ]; then
                    printf 'D\\t%s\\n' "$p"
                else
                    printf 'F\\t%s\\n' "$p"
                fi
            done < <(fd "\${args[@]}" -- "$1" "$2" 2>/dev/null)
        `;
    }

    function refreshBase(mode: string, force: bool): void {
        const filterSpec = parseFilterSpec(mode);
        const now = Date.now();

        if (filterSpec.filter === "files") {
            if (force || (specFileEntries.length === 0 && !specFilesProc.running)) {
                if (specFilesProc.running)
                    specFilesProc.running = false;
                const excludes = defaultExcludes.map(e => `--exclude '${e}'`).join(" ");
                const extFlags = extFlagsFor(filterSpec.exts);
                specFilesProc.command = ["bash", "-c", `
                    args=(--hidden --max-depth 5 --type f --max-results 50 --color never ${extFlags} ${excludes})
                    if [ -f "$HOME/.config/frost/global_ignores" ]; then
                        args+=(--ignore-file "$HOME/.config/frost/global_ignores")
                    fi
                    fd "\${args[@]}" . "$HOME" 2>/dev/null
                `];
                specFilesProc.running = true;
            }
            return;
        }

        if (!zoxideProc.running && (force || zoxideEntries.length === 0 || now - lastZoxideRefresh > 15000))
            zoxideProc.running = true;

        if (!baseDirsProc.running && (baseEntries.length === 0 || now - lastBaseRefresh > 30000))
            baseDirsProc.running = true;
    }

    function reloadPaths(mode: string): void {
        fdDebounce.stop();
        if (fdProc.running)
            fdProc.running = false;
        if (specFilesProc.running)
            specFilesProc.running = false;
        fdEntries = [];
        specFileEntries = [];
        activeFdKey = "";
        refreshBase(mode, true);
        revision++;
    }

    // Safe to call from a binding (never mutates `revision` synchronously).
    function syncPathSearch(rawQuery: string, mode: string): void {
        const parsed = parseSearch(rawQuery, mode);
        const q = parsed.query;
        const filter = parsed.filter;
        const exts = parsed.exts;

        if (q.length < 2) {
            fdDebounce.stop();
            if (fdProc.running)
                fdProc.running = false;
            if (fdEntries.length > 0 || activeFdKey !== "") {
                activeFdKey = "";
                Qt.callLater(() => {
                    root.fdEntries = [];
                    root.revision++;
                });
            }
            return;
        }

        const key = `${filter}:${exts.join(",")}:${q}`;
        if (key === activeFdKey)
            return;

        pendingFdQuery = q;
        pendingFdFilter = filter;
        pendingFdExts = exts;
        fdDebounce.restart();
    }

    function queryPaths(rawQuery: string, mode: string, maxResults: int): var {
        void revision;

        const parsed = parseSearch(rawQuery, mode);
        const q = parsed.query;
        const filter = parsed.filter;
        const seen = {};
        const pool = [];

        if (filter === "files") {
            for (const entry of specFileEntries) {
                if (!seen[entry.path]) {
                    seen[entry.path] = true;
                    pool.push(entry);
                }
            }
        } else {
            for (const entry of zoxideEntries) {
                if (!seen[entry.path]) {
                    seen[entry.path] = true;
                    pool.push(entry);
                }
            }
            for (const entry of baseEntries) {
                if (!seen[entry.path]) {
                    seen[entry.path] = true;
                    pool.push(entry);
                }
            }
        }

        for (const entry of fdEntries) {
            if (filter === "dirs" && !entry.isDir)
                continue;
            if (filter === "files" && entry.isDir)
                continue;
            if (!seen[entry.path]) {
                seen[entry.path] = true;
                pool.push(entry);
            }
        }

        let results;
        if (!q) {
            results = pool.slice(0, maxResults);
        } else {
            const needleLower = q.toLowerCase();
            const tokens = needleLower.split(/\s+/).filter(t => t.length > 0);
            const scored = [];
            for (let i = 0; i < pool.length; i++) {
                const entry = pool[i];
                const score = scoreEntry(needleLower, tokens, entry);
                if (score > 0)
                    scored.push({
                        entry: entry,
                        score: score
                    });
            }
            scored.sort((a, b) => b.score - a.score);
            results = scored.slice(0, maxResults).map(item => item.entry);
        }

        if (q.startsWith("/") || q.startsWith("~/")) {
            const expanded = q.startsWith("~/") ? `${Paths.home}/${q.slice(2)}` : q;
            const cleanExpanded = expanded.length > 1 ? expanded.replace(/\/+$/, "") : expanded;
            if (!results.some(e => e.path === cleanExpanded)) {
                const literalEntry = makeEntry(expanded, q.endsWith("/"), false, 999);
                results = results.length === 0 ? [literalEntry] : results.concat([literalEntry]);
            }
        }

        return results.slice(0, maxResults);
    }

    function runTemplate(template: string, entry: var): void {
        if (!template || !entry || !entry.path)
            return;

        const targetPath = entry.path;
        const targetDir = entry.isDir ? targetPath : parentDir(targetPath);
        const name = entry.name || "";

        Quickshell.execDetached(["zoxide", "add", targetDir]);

        const hasPlaceholder = template.includes("{path}") || template.includes("{dir}") || template.includes("{name}");
        if (hasPlaceholder) {
            const expanded = template.split("{path}").join(shellQuote(targetPath)).split("{dir}").join(shellQuote(targetDir)).split("{name}").join(shellQuote(name));
            Quickshell.execDetached({
                command: ["bash", "-c", expanded],
                workingDirectory: targetDir
            });
        } else {
            Quickshell.execDetached({
                command: ["bash", "-c", template, "--", targetPath, targetDir, name],
                workingDirectory: targetDir
            });
        }
    }

    function openPath(entry: var, mode: string, alternate: bool): void {
        if (!entry || !entry.path)
            return;

        if (mode === "pick" && activePickSpec) {
            const cmd = alternate ? (activePickSpec.altCommand || activePickSpec.command) : activePickSpec.command;
            runTemplate(cmd, entry);
            return;
        }

        const effectiveMode = alternate ? (mode === "edit" ? "term" : "edit") : mode;
        const targetPath = entry.path;
        const isDir = entry.isDir;
        const targetDir = isDir ? targetPath : parentDir(targetPath);

        const termOverride = String(root.settings?.terminalCommand ?? "").trim();
        const editorOverride = String(root.settings?.editorCommand ?? "").trim();

        if (effectiveMode === "term" && termOverride) {
            runTemplate(termOverride, entry);
            return;
        }
        if (effectiveMode === "edit" && editorOverride) {
            runTemplate(editorOverride, entry);
            return;
        }

        const configuredTerm = GlobalConfig.general.apps.terminal;
        const envTerm = Quickshell.env("TERMINAL");
        const terminal = configuredTerm && configuredTerm.length > 0 ? [...configuredTerm] : (envTerm ? [envTerm] : ["foot"]);
        const editor = Quickshell.env("EDITOR") || Quickshell.env("VISUAL") || "vi";

        Quickshell.execDetached(["zoxide", "add", targetDir]);

        if (effectiveMode === "term") {
            Quickshell.execDetached({
                command: terminal,
                workingDirectory: targetDir
            });
        } else {
            const fallbackCmd = isDir ? [...terminal, "-e", editor] : [...terminal, "-e", editor, targetPath];
            const fallbackQuoted = fallbackCmd.map(arg => shellQuote(arg)).join(" ");
            Quickshell.execDetached({
                command: ["bash", "-c", `ed=$(xdg-mime query default text/plain 2>/dev/null); if [ -n "$ed" ]; then exec gtk-launch "$ed" "$1"; else exec ${fallbackQuoted}; fi`, "--", targetPath],
                workingDirectory: targetDir
            });
        }
    }

    // --- Custom CLI command picker ---
    function runCustomQuery(q: string): void {
        if (!activeCustomSpec || !activeCustomSpec.queryCmd)
            return;

        const cmd = activeCustomSpec.queryCmd.includes("{query}") ? activeCustomSpec.queryCmd.split("{query}").join(shellQuote(q)) : activeCustomSpec.queryCmd;

        if (customProc.running)
            customProc.running = false;
        customProc.command = ["bash", "-c", cmd, "--", q];
        customProc.running = true;
    }

    function reloadCustom(spec: var): void {
        customDebounce.stop();
        if (customProc.running)
            customProc.running = false;

        activeCustomSpec = spec;
        customItems = [];
        lastCustomQuery = "";
        pendingCustomQuery = "";
        revision++;

        if (spec && (spec.minChars ?? 0) <= 0)
            runCustomQuery("");
    }

    function syncCustomSearch(rawQuery: string): void {
        if (!activeCustomSpec)
            return;

        const q = String(rawQuery ?? "").trim();
        const minChars = activeCustomSpec.minChars ?? 0;

        if (q.length < minChars) {
            customDebounce.stop();
            if (customProc.running)
                customProc.running = false;
            if (customItems.length > 0 || lastCustomQuery !== "") {
                lastCustomQuery = "";
                Qt.callLater(() => {
                    root.customItems = [];
                    root.revision++;
                });
            }
            return;
        }

        if (q === lastCustomQuery)
            return;

        pendingCustomQuery = q;
        customDebounce.restart();
    }

    function acceptCustom(entry: var, alternate: bool): void {
        if (!entry || !activeCustomSpec)
            return;

        const template = alternate ? (activeCustomSpec.altCmd || activeCustomSpec.acceptCmd) : activeCustomSpec.acceptCmd;
        if (!template)
            return;

        const value = entry.value ?? "";
        const title = entry.title ?? "";
        const subtitle = entry.subtitle ?? "";

        const hasPlaceholder = template.includes("{value}") || template.includes("{title}") || template.includes("{subtitle}");
        if (hasPlaceholder) {
            const expanded = template.split("{value}").join(shellQuote(value)).split("{title}").join(shellQuote(title)).split("{subtitle}").join(shellQuote(subtitle));
            Quickshell.execDetached(["bash", "-c", expanded]);
        } else {
            Quickshell.execDetached(["bash", "-c", template, "--", value, title, subtitle]);
        }
    }

    // --- Opening / toggling launcher into a provider action ---
    function toggleAction(action: string, key: string): void {
        if (Hypr.hasFullscreenWindow(Hypr.focusedMonitor))
            return;
        const state = ShellState.forActive();
        if (!state)
            return;

        if (state.launcher && lastOpenedKey === key) {
            state.launcher = false;
            lastOpenedKey = "";
            return;
        }

        lastOpenedKey = key;
        const initial = `${GlobalConfig.launcher.actionPrefix}${action} `;
        if (state.launcher) {
            state.launcher = false;
            Qt.callLater(() => {
                ShellState.launcherInitialSearch = initial;
                state.launcher = true;
            });
        } else {
            ShellState.launcherInitialSearch = initial;
            state.launcher = true;
        }
    }

    function shutdown(): void {
        fdDebounce.stop();
        customDebounce.stop();
        if (zoxideProc.running)
            zoxideProc.running = false;
        if (baseDirsProc.running)
            baseDirsProc.running = false;
        if (specFilesProc.running)
            specFilesProc.running = false;
        if (fdProc.running)
            fdProc.running = false;
        if (customProc.running)
            customProc.running = false;
    }

    function onUnload(): void {
        Hooks.unregister("spanishsyntax/pathpicker");
    }

    onEditActionChanged: Hooks.setValue("launcher.action.edit", root.owner, root.editAction)
    onTermActionChanged: Hooks.setValue("launcher.action.term", root.owner, root.termAction)

    Component.onCompleted: {
        Hooks.setValue("pathpicker.store", root.owner, root);
        Hooks.setValue("launcher.action.edit", root.owner, root.editAction);
        Hooks.setValue("launcher.action.term", root.owner, root.termAction);
    }

    Component.onDestruction: shutdown()

    // Hyprland global shortcuts:
    //   hl.dsp.global("caelestia-plugins:pathEdit")
    //   hl.dsp.global("caelestia-plugins:pathTerm")
    // qmllint disable unresolved-type
    GlobalShortcut {
        // qmllint enable unresolved-type
        appid: "caelestia-plugins"
        name: "pathEdit"
        description: "Open path picker in editor mode"
        onPressed: {
            root.refreshBase("edit", true);
            root.toggleAction(root.editAction, "edit");
        }
    }

    // qmllint disable unresolved-type
    GlobalShortcut {
        // qmllint enable unresolved-type
        appid: "caelestia-plugins"
        name: "pathTerm"
        description: "Open path picker in terminal directory mode"
        onPressed: {
            root.refreshBase("term", true);
            root.toggleAction(root.termAction, "term");
        }
    }

    // `qs -c caelestia ipc call pathpicker edit|term|pick|custom|close`
    IpcHandler {
        function edit(): void {
            root.refreshBase("edit", true);
            root.toggleAction(root.editAction, "edit");
        }

        function term(): void {
            root.refreshBase("term", true);
            root.toggleAction(root.termAction, "term");
        }

        function pick(filter: string, placeholder: string, icon: string, command: string, altCommand: string): void {
            const spec = {
                id: `pick:${filter}:${placeholder}:${command}:${altCommand}`,
                filter: filter || "all",
                placeholder: placeholder || "Select path...",
                icon: icon || "folder_open",
                command: command,
                altCommand: altCommand
            };
            root.activePickSpec = spec;
            root.reloadPaths("pick");
            root.toggleAction(root.pickAction, spec.id);
        }

        function custom(placeholder: string, icon: string, minChars: int, queryCmd: string, acceptCmd: string, altCmd: string): void {
            const spec = {
                id: `custom:${placeholder}:${queryCmd}:${acceptCmd}`,
                placeholder: placeholder || "Search...",
                icon: icon || "manage_search",
                minChars: Math.max(0, minChars),
                queryCmd: queryCmd,
                acceptCmd: acceptCmd,
                altCmd: altCmd
            };
            root.reloadCustom(spec);
            root.toggleAction(root.customAction, spec.id);
        }

        function close(): void {
            const state = ShellState.forActive();
            if (state)
                state.launcher = false;
            root.lastOpenedKey = "";
        }

        target: "pathpicker"
    }

    Timer {
        id: fdDebounce

        interval: 90
        onTriggered: {
            const q = root.pendingFdQuery;
            const filter = root.pendingFdFilter;
            const exts = root.pendingFdExts;
            if (q.length < 2)
                return;

            root.activeFdKey = `${filter}:${exts.join(",")}:${q}`;

            let searchRoot = Paths.home;
            let patternInput = q;
            if (q.startsWith("/") || q.startsWith("~/")) {
                const expanded = q.startsWith("~/") ? `${Paths.home}/${q.slice(2)}` : q;
                const slash = expanded.lastIndexOf("/");
                if (slash > 0) {
                    searchRoot = expanded.slice(0, slash);
                    patternInput = expanded.slice(slash + 1);
                }
            }

            const tokens = patternInput.trim().split(/\s+/).filter(t => t.length > 0).map(t => root.escapeRegex(t));
            const regex = tokens.length > 0 ? tokens.join(".*") : ".";

            if (fdProc.running)
                fdProc.running = false;
            fdProc.command = ["bash", "-c", root.buildFdScript(filter, exts), "--", regex, searchRoot];
            fdProc.running = true;
        }
    }

    Timer {
        id: customDebounce

        interval: 120
        onTriggered: {
            root.lastCustomQuery = root.pendingCustomQuery;
            root.runCustomQuery(root.pendingCustomQuery);
        }
    }

    Process {
        id: zoxideProc

        command: ["zoxide", "query", "-l"]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n").filter(l => l.length > 0);
                root.zoxideEntries = lines.map((p, idx) => root.makeEntry(p, true, true, idx));
                root.lastZoxideRefresh = Date.now();
                root.revision++;
            }
        }
    }

    Process {
        id: baseDirsProc

        command: ["bash", "-c", `
            args=(--hidden --max-depth 3 --type d --color never ${root.defaultExcludes.map(e => `--exclude '${e}'`).join(" ")})
            if [ -f "$HOME/.config/frost/global_ignores" ]; then
                args+=(--ignore-file "$HOME/.config/frost/global_ignores")
            fi
            fd "\${args[@]}" . "$HOME" 2>/dev/null
        `]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n").filter(l => l.length > 0);
                lines.sort((a, b) => {
                    const da = a.split("/").length;
                    const db = b.split("/").length;
                    return da !== db ? da - db : a.localeCompare(b);
                });
                root.baseEntries = lines.map(p => root.makeEntry(p, true, false, 999));
                root.lastBaseRefresh = Date.now();
                root.revision++;
            }
        }
    }

    Process {
        id: specFilesProc

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n").filter(l => l.length > 0);
                lines.sort((a, b) => {
                    const da = a.split("/").length;
                    const db = b.split("/").length;
                    return da !== db ? da - db : a.localeCompare(b);
                });
                root.specFileEntries = lines.map(p => root.makeEntry(p, false, false, 999));
                root.revision++;
            }
        }
    }

    Process {
        id: fdProc

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n").filter(l => l.length > 0);
                const parsed = [];
                for (const line of lines) {
                    const tab = line.indexOf("\t");
                    if (tab < 0)
                        continue;
                    const isDir = line.slice(0, tab) === "D";
                    const p = line.slice(tab + 1);
                    if (p)
                        parsed.push(root.makeEntry(p, isDir, false, 999));
                }
                root.fdEntries = parsed;
                root.revision++;
            }
        }
    }

    Process {
        id: customProc

        stdout: StdioCollector {
            onStreamFinished: {
                const defaultIcon = root.activeCustomSpec?.icon || "chevron_right";
                const lines = text.split("\n").filter(l => l.length > 0).slice(0, 50);
                const parsed = [];

                for (const line of lines) {
                    const parts = line.split("\t");
                    if (parts.length >= 2) {
                        parsed.push({
                            title: parts[0],
                            subtitle: parts[1] || "",
                            icon: parts[2] || defaultIcon,
                            value: parts[3] !== undefined && parts[3] !== "" ? parts[3] : parts[0],
                            badge: parts[4] || ""
                        });
                    } else {
                        parsed.push({
                            title: line,
                            subtitle: "",
                            icon: defaultIcon,
                            value: line,
                            badge: ""
                        });
                    }
                }

                root.customItems = parsed;
                root.revision++;
            }
        }
    }
}
