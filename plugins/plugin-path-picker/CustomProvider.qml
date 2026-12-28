// Launcher provider for arbitrary CLI query menus driven by `pathpicker custom ...` IPC.
pragma ComponentBehavior: Bound

import QtQuick
import Caelestia.Plugins
import qs.services

QtObject {
    id: root

    required property SettingsObject settings

    readonly property var store: Hooks.value("pathpicker.store", null)
    readonly property string action: String(root.settings?.customAction ?? "custom").trim() || "custom"
    readonly property string actionDescription: root.store?.activeCustomSpec?.placeholder || "Run a custom CLI menu"
    readonly property string actionIcon: root.store?.activeCustomSpec?.icon || "manage_search"
    readonly property int limit: Math.max(5, Number(root.settings?.limit) || 50)

    function query(text: string): var {
        const store = root.store;
        if (!store)
            return [];

        void store.revision;
        store.syncCustomSearch(text);

        const items = Array.isArray(store.customItems) ? store.customItems : [];
        return items.slice(0, root.limit).map(entry => ({
                    name: entry.title,
                    description: entry.badge ? (entry.subtitle ? `${entry.subtitle} · ${entry.badge}` : entry.badge) : (entry.subtitle || ""),
                    icon: entry.icon || "chevron_right",
                    activate: (screenState, alternate) => store.acceptCustom(entry, alternate === true),
                    altActivate: screenState => store.acceptCustom(entry, true)
                }));
    }
}
