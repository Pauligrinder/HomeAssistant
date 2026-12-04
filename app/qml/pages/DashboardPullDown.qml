import QtQuick 2.6
import Sailfish.Silica 1.0

PullDownMenu {
    id: menu
    property var page
    property bool blocked: false
    visible: !menu.blocked
    enabled: !menu.blocked

    MenuItem {
        text: i18n.translation("edit_dashboard")
        visible: {
            var dash = menu.page ? menu.page.dashboard : null
            if (!dash)
                return false
            dash.userIsAdmin
            dash.dashboards
            dash.switcherItems
            return dash.canEditDashboard(menu.page.boundPath)
        }
        onClicked: if (menu.page) menu.page.openEditDashboard()
    }
    MenuItem {
        text: i18n.translation("change_dashboard")
        visible: {
            var dash = menu.page ? menu.page.dashboard : null
            return !!(dash && dash.switcherItems && dash.switcherItems.length > 1)
        }
        onClicked: if (menu.page) menu.page.openDashboardSwitcher()
    }
    MenuItem {
        text: i18n.translation("toggle_native_web_dashboard")
        visible: !!(menu.page && menu.page.hassClient && menu.page.hassClient.dashboardModeToggleEnabled)
        onClicked: {
            if (menu.page && menu.page.hassClient)
                menu.page.hassClient.nativeDashboardEnabled = !menu.page.hassClient.nativeDashboardEnabled
        }
    }
    MenuItem {
        text: i18n.translation("settings")
        onClicked: if (menu.page) menu.page.openSettings()
    }
    MenuItem {
        text: i18n.translation("refresh")
        onClicked: {
            var dash = menu.page ? menu.page.dashboard : null
            if (dash)
                dash.refresh()
        }
    }
}
