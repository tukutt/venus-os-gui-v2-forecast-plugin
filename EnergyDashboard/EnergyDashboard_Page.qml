/*
** EnergyDashboard — Venus OS GUIv2 plugin.
**
** Live energy dashboard: animated flow diagram (solar, grid, battery, house,
** car) plus detail tiles (battery, vehicles + EV chargers, SolarSense).
**
** Registered by scripts/deploy.sh as:
**   * a navigation page (main navigation bar, gui-v2 >= v1.4.6), and
**   * a plugin settings page (Settings → Integrations → UI plugins).
**
** Landscape: diagram on the left, tiles on the right.
** Portrait (remote console on a phone): diagram on top, tiles below.
*/

import QtQuick
import Victron.GuiPlugins

PluginPage {
	id: root

	readonly property bool portrait: PluginPalette.orientation === Qt.PortraitOrientation
	readonly property real margin: 12

	//% "Energy"
	title: qsTrId("energydashboard_title")

	// Nothing here takes the key focus.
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

	EnergyData {
		id: energyData
	}

	Flickable {
		id: flickable
		anchors.fill: parent
		clip: true
		flickableDirection: Flickable.VerticalFlick
		boundsBehavior: Flickable.StopAtBounds
		contentWidth: width
		contentHeight: root.portrait
			? flow.height + tiles.height + 3 * root.margin
			: Math.max(flow.height, tiles.height) + 2 * root.margin

		EnergyFlow {
			id: flow
			energy: energyData
			x: root.margin
			y: root.margin
			width: root.portrait
				? flickable.width - 2 * root.margin
				: (flickable.width - 3 * root.margin) * 0.58
			height: root.portrait
				? Math.min(width * 0.9, 420)
				: flickable.height - 2 * root.margin
		}

		Column {
			id: tiles
			x: root.portrait ? root.margin : flow.x + flow.width + root.margin
			y: root.portrait ? flow.y + flow.height + root.margin : root.margin
			width: root.portrait
				? flickable.width - 2 * root.margin
				: flickable.width - flow.width - 3 * root.margin
			spacing: root.margin

			BatteryTile {
				width: tiles.width
				energy: energyData
			}
			VehiclesTile {
				width: tiles.width
				energy: energyData
			}
			SolarSenseTile {
				width: tiles.width
				energy: energyData
			}
		}
	}
}
