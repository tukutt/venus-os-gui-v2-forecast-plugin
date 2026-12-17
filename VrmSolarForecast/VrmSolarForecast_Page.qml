/*
** VrmSolarForecast — Venus OS GUIv2 plugin.
**
** Main page. Registered by scripts/deploy.sh as:
**   * a navigation page (main navigation bar, gui-v2 >= v1.4.6), and
**   * a plugin settings page (Settings → Integrations → UI Plugins).
**
** Plugin API rules (gui-v2 .github/gui-plugins.md): import only
** Victron.GuiPlugins + Qt modules, and use PluginPage as the base type.
*/

import QtQuick
import Victron.GuiPlugins

PluginPage {
	id: root

	//% "Solar Forecast"
	title: qsTrId("vrmsolarforecast_page_title")

	// The day tabs are touch-only (MouseArea): nothing here takes the key
	// focus, so Up from the navigation bar must not enter the page.
	focusPolicy: Qt.NoFocus

	// Full screen when idle, like Overview: the nav bar hides after a few seconds.
	// PluginPage has no setting for it (gui-v2 v1.4.8), so set it on the native
	// page that hosts this one: PluginPage < Loader < SwipeViewPage. That is not
	// part of the plugin API; if the structure changes, the nav bar just stays.
	// Opened from Settings, the page has another host, which is left alone.
	Component.onCompleted: {
		var host = parent ? parent.parent : null
		if (host && host.fullScreenWhenIdle === false)
			host.fullScreenWhenIdle = true
	}

	ForecastPanel {
		anchors.fill: parent
		anchors.margins: 12
	}
}
