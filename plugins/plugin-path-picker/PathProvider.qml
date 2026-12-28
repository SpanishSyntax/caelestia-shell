// Launcher provider for path picking (`edit`, `term`, and IPC-configured `pick` modes).
// Backs three entry points via the manifest `mode` property.
pragma ComponentBehavior: Bound

import QtQuick
import Caelestia.Plugins
import qs.services

QtObject {
    id: root

    required property SettingsObject settings

    // Injected from manifest properties: "edit", "term", or "pick".
    property string mode: "edit"

    readonly property var store: Hooks.value("pathpicker.store", null)
    readonly property string action: {
        if (root.mode === "term")
            return String(root.settings?.termAction ?? "term").trim() || "term";
        if (root.mode === "pick")
            return String(root.settings?.pickAction ?? "pick").trim() || "pick";
        return String(root.settings?.editAction ?? "edit").trim() || "edit";
    }
    readonly property string actionDescription: {
        if (root.mode === "term")
            return "Open terminal in directory (Shift+Enter: editor)";
        if (root.mode === "pick")
            return root.store?.activePickSpec?.placeholder || "Pick a file or directory";
        return "Open file or directory in editor (Shift+Enter: terminal)";
    }
    readonly property string actionIcon: {
        if (root.mode === "term")
            return "terminal";
        if (root.mode === "pick")
            return root.store?.activePickSpec?.icon || "folder_open";
        return "code";
    }
    readonly property int limit: Math.max(5, Number(root.settings?.limit) || 40)

    function query(text: string): var {
        const store = root.store;
        if (!store)
            return [];

        store.refreshBase(root.mode, false);
        store.syncPathSearch(text, root.mode);

        const entries = store.queryPaths(text, root.mode, root.limit);
        return entries.map(entry => ({
                    name: entry.name,
                    description: entry.parentDisplay,
                    icon: entry.icon,
                    activate: (screenState, alternate) => store.openPath(entry, root.mode, alternate === true),
                    altActivate: screenState => store.openPath(entry, root.mode, true)
                }));
    }

    Component.onCompleted: if (root.store)
        root.store.refreshBase(root.mode, false)

    onStoreChanged: if (root.store)
        root.store.refreshBase(root.mode, false)
}
