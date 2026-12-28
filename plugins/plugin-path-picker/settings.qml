import Caelestia.Plugins

SettingsObject {
    property string editAction: "edit"
    property string termAction: "term"
    property string pickAction: "pick"
    property string customAction: "custom"
    property int limit: 40
    property int maxDepth: 6
    property string terminalCommand: ""
    property string editorCommand: ""

    SettingMeta on editAction {
        label: "Editor picker command"
        description: "Launcher command name for opening files or directories in your editor (e.g. >edit)."
        icon: "code"
        inputType: SettingMeta.TextField
    }

    SettingMeta on termAction {
        label: "Terminal picker command"
        description: "Launcher command name for opening a terminal in a directory (e.g. >term)."
        icon: "terminal"
        inputType: SettingMeta.TextField
    }

    SettingMeta on pickAction {
        label: "IPC path picker command"
        description: "Launcher command name used by `qs -c caelestia ipc call pathpicker pick ...`."
        icon: "folder_open"
        inputType: SettingMeta.TextField
    }

    SettingMeta on customAction {
        label: "Custom CLI picker command"
        description: "Launcher command name used by `qs -c caelestia ipc call pathpicker custom ...`."
        icon: "manage_search"
        inputType: SettingMeta.TextField
    }

    SettingMeta on limit {
        label: "Result limit"
        description: "Maximum number of results returned per query."
        icon: "format_list_numbered"
        inputType: SettingMeta.SpinBox
        min: 5
        max: 100
        step: 5
    }

    SettingMeta on maxDepth {
        label: "Search depth"
        description: "Maximum directory recursion depth for live `fd` searches."
        icon: "account_tree"
        inputType: SettingMeta.SpinBox
        min: 2
        max: 10
        step: 1
    }

    SettingMeta on terminalCommand {
        label: "Terminal command override"
        description: "Optional shell command to launch a terminal (defaults to shell terminal app or $TERMINAL)."
        icon: "terminal"
        inputType: SettingMeta.TextField
    }

    SettingMeta on editorCommand {
        label: "Editor command override"
        description: "Optional shell command with {path}/{dir} or $1 (defaults to xdg-mime text/plain or $EDITOR in terminal)."
        icon: "edit_note"
        inputType: SettingMeta.TextField
    }
}
